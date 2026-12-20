#!/bin/bash
# Machera VPS baseline (run as root on a fresh Ubuntu 24.04 after a Contabo
# install, before any deploy). Idempotent: safe to run again.
#
# Why: in 2026 the server was taken over through root PASSWORD login. Contabo's
# image enables it twice: /etc/ssh/sshd_config.d/50-cloud-init.conf
# ("PasswordAuthentication yes", read before Ubuntu's "no", so it wins) and
# cloud-init's ssh_pwauth, which rewrites that file. This script closes both.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# --- SSH: keys only -------------------------------------------------------
test -s /root/.ssh/authorized_keys || { echo "no authorized_keys - refusing to lock SSH"; exit 1; }
cat > /etc/ssh/sshd_config.d/00-machera.conf <<'EOF'
# Machera baseline - first file wins in sshd, so this beats cloud-init's.
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
PubkeyAuthentication yes
PermitEmptyPasswords no
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
EOF
rm -f /etc/ssh/sshd_config.d/50-cloud-init.conf
sed -i 's/^PermitRootLogin yes/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config
# stop cloud-init from turning password login back on at the next boot
printf 'ssh_pwauth: false\n' > /etc/cloud/cloud.cfg.d/99-ssh.cfg
sshd -t
systemctl reload ssh
sshd -T | grep -E '^(passwordauthentication|permitrootlogin|kbdinteractiveauthentication) '

# --- packages, automatic security updates, swap ---------------------------
apt-get update -qq
apt-get upgrade -y -qq >/dev/null
apt-get install -y -qq ufw fail2ban nginx certbot python3-certbot-nginx unattended-upgrades >/dev/null
systemctl enable --now unattended-upgrades >/dev/null
if ! swapon --show | grep -q /swapfile; then
  fallocate -l 8G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
sysctl -qw vm.swappiness=10
grep -q '^vm.swappiness' /etc/sysctl.conf || echo 'vm.swappiness=10' >> /etc/sysctl.conf

# --- firewall: SSH + web only ---------------------------------------------
# Docker-published ports bypass ufw, so every compose file binds 127.0.0.1 only.
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow 22/tcp >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null
ufw status | head -8

# --- fail2ban: ban SSH guessers -------------------------------------------
cat > /etc/fail2ban/jail.d/machera.local <<'EOF'
[sshd]
enabled = true
backend = systemd
maxretry = 4
findtime = 10m
bantime = 24h
EOF
systemctl enable fail2ban >/dev/null && systemctl restart fail2ban
nginx -t 2>&1 | tail -1
echo "baseline OK"
