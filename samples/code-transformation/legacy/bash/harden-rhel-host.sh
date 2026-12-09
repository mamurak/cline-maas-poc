#!/bin/bash
# harden-rhel-host.sh - baseline hardening for RHEL 8/9 servers
# Run as root after provisioning:  ./harden-rhel-host.sh [web|db|plain]
# Keys for admin users are read from ./keys/<user>.pub
# SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.

ROLE=${1:-plain}
LOG=/var/log/hardening.log
ADMINS="alexd srivera tnguyen"
NTP_SERVERS="ntp1.corp.example.com ntp2.corp.example.com"
SYSLOG_SERVER=192.0.2.30

echo "$(date) hardening start role=$ROLE" >> $LOG

# --- packages -------------------------------------------------------------
dnf -y install chrony audit firewalld aide rsyslog vim-enhanced tmux >> $LOG 2>&1
dnf -y remove telnet-server rsh-server tftp-server ypbind >> $LOG 2>&1
if [ "$ROLE" == "web" ]; then
  dnf -y install nginx
  systemctl enable nginx
fi

# --- ssh ------------------------------------------------------------------
cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak.$(date +%s)
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config
sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
sed -i 's/^#\?X11Forwarding.*/X11Forwarding no/' /etc/ssh/sshd_config
echo "ClientAliveInterval 300" >> /etc/ssh/sshd_config
echo "ClientAliveCountMax 2" >> /etc/ssh/sshd_config
echo "Banner /etc/issue.net" >> /etc/ssh/sshd_config
systemctl restart sshd

cat > /etc/issue.net <<'EOF'
Authorized use only. All activity is logged and monitored.
EOF
cp /etc/issue.net /etc/issue

# --- admin users ----------------------------------------------------------
for u in $ADMINS; do
  id $u >/dev/null 2>&1 || useradd -m -G wheel -s /bin/bash $u
  mkdir -p /home/$u/.ssh
  cat ./keys/$u.pub >> /home/$u/.ssh/authorized_keys
  chmod 700 /home/$u/.ssh
  chmod 600 /home/$u/.ssh/authorized_keys
  chown -R $u:$u /home/$u/.ssh
done
echo "%wheel ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/wheel-nopasswd

# --- firewall -------------------------------------------------------------
systemctl enable --now firewalld
firewall-cmd --permanent --remove-service=cockpit
firewall-cmd --permanent --add-rich-rule='rule family="ipv4" source address="198.51.100.0/24" service name="ssh" accept'
firewall-cmd --permanent --remove-service=ssh
if [ "$ROLE" == "web" ]; then
  firewall-cmd --permanent --add-service=http
  firewall-cmd --permanent --add-service=https
fi
if [ "$ROLE" == "db" ]; then
  firewall-cmd --permanent --add-rich-rule='rule family="ipv4" source address="192.0.2.0/24" port port="5432" protocol="tcp" accept'
fi
firewall-cmd --reload

# --- kernel parameters ----------------------------------------------------
cat >> /etc/sysctl.conf <<'EOF'
net.ipv4.ip_forward = 0
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.all.log_martians = 1
net.ipv4.tcp_syncookies = 1
kernel.dmesg_restrict = 1
EOF
sysctl -p

# --- time and logging -----------------------------------------------------
sed -i '/^pool /d' /etc/chrony.conf
for s in $NTP_SERVERS; do
  echo "server $s iburst" >> /etc/chrony.conf
done
systemctl enable --now chronyd
systemctl restart chronyd

echo "*.* @@$SYSLOG_SERVER:514" > /etc/rsyslog.d/90-forward.conf
systemctl restart rsyslog

# --- audit and integrity --------------------------------------------------
echo "-w /etc/passwd -p wa -k identity" >> /etc/audit/rules.d/hardening.rules
echo "-w /etc/sudoers -p wa -k scope" >> /etc/audit/rules.d/hardening.rules
augenrules --load
aide --init && mv /var/lib/aide/aide.db.new.gz /var/lib/aide/aide.db.gz

# --- cron: clean /tmp files older than 10 days ----------------------------
echo "0 3 * * * root find /tmp -type f -mtime +10 -delete" >> /etc/crontab

# --- SELinux must be enforcing --------------------------------------------
setenforce 1
sed -i 's/^SELINUX=.*/SELINUX=enforcing/' /etc/selinux/config

echo "$(date) hardening done" >> $LOG
echo "Done. Reboot recommended."
