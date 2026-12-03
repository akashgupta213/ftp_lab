#!/bin/bash
# setup_server.sh - turn a fresh Ubuntu/Debian laptop into the dedicated FTP server.
# Run ONCE, with internet (Wi-Fi), before connecting the cable:   sudo ./setup_server.sh
# Result: vsftpd running, user ftpuser/ftppass, files stored in /srv/ftp,
#         firewall open for the cable subnet only.
FTP_USER=ftpuser
FTP_PASS=ftppass
FTP_ROOT=/srv/ftp
LINK_NET=${LINK_NET:-192.168.50.0/24}
PASS=0; FAIL=0
ok(){ echo "[PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "[FAIL] $1"; FAIL=$((FAIL+1)); }

[ "$(id -u)" = 0 ] || { echo "STOP: run with sudo:  sudo $0"; exit 1; }
command -v apt-get >/dev/null || { echo "STOP: this script needs apt (Ubuntu/Debian)"; exit 1; }

echo "== 1. Install packages (needs internet) =="
export DEBIAN_FRONTEND=noninteractive
if apt-get update -qq && apt-get install -y -qq vsftpd openssh-server iperf3 curl >/dev/null; then
  echo "installed: vsftpd openssh-server iperf3 curl"
else
  echo "STOP: package install failed. Is the laptop connected to the internet?"; exit 1
fi

echo "== 2. FTP user and storage folder $FTP_ROOT =="
if id "$FTP_USER" >/dev/null 2>&1; then
  usermod -d "$FTP_ROOT" -s /bin/bash "$FTP_USER"      # user already exists: make sure home = $FTP_ROOT
else
  useradd -d "$FTP_ROOT" -s /bin/bash "$FTP_USER"
fi
echo "$FTP_USER:$FTP_PASS" | chpasswd
mkdir -p "$FTP_ROOT" /var/run/vsftpd/empty
chown "$FTP_USER:$FTP_USER" "$FTP_ROOT"
chmod 755 "$FTP_ROOT"
ls -ld "$FTP_ROOT"

echo "== 3. vsftpd configuration =="
[ -f /etc/vsftpd.conf.orig ] || cp /etc/vsftpd.conf /etc/vsftpd.conf.orig 2>/dev/null
cat > /etc/vsftpd.conf <<'CONF'
listen=YES
listen_ipv6=NO
anonymous_enable=NO
local_enable=YES
write_enable=YES
local_umask=022
chroot_local_user=YES
allow_writeable_chroot=YES
secure_chroot_dir=/var/run/vsftpd/empty
pam_service_name=vsftpd
pasv_enable=YES
pasv_min_port=50000
pasv_max_port=50100
seccomp_sandbox=NO
xferlog_enable=YES
xferlog_std_format=NO
log_ftp_protocol=YES
vsftpd_log_file=/var/log/vsftpd.log
CONF
echo "written: /etc/vsftpd.conf (original saved as /etc/vsftpd.conf.orig)"

echo "== 4. SSH: allow normal users, never ftpuser =="
mkdir -p /etc/ssh/sshd_config.d
echo "DenyUsers $FTP_USER" > /etc/ssh/sshd_config.d/10-deny-ftpuser.conf
systemctl enable ssh >/dev/null 2>&1; systemctl reload ssh >/dev/null 2>&1 || systemctl restart ssh >/dev/null 2>&1

echo "== 5. Firewall: only the cable subnet $LINK_NET may connect =="
if command -v ufw >/dev/null 2>&1; then
  ufw allow from "$LINK_NET" to any port 21 proto tcp >/dev/null
  ufw allow from "$LINK_NET" to any port 50000:50100 proto tcp >/dev/null
  ufw allow from "$LINK_NET" to any port 22 proto tcp >/dev/null
  ufw allow from "$LINK_NET" to any port 5201 proto tcp >/dev/null
  ufw --force enable >/dev/null
  ufw status | head -12
else
  echo "ufw not installed: no firewall change made"
fi

echo "== 6. Start vsftpd (also at every boot) =="
systemctl enable vsftpd >/dev/null 2>&1
systemctl restart vsftpd
sleep 2

echo "== 7. Self-test (on this laptop) =="
systemctl is-active --quiet vsftpd && ok "vsftpd service is running" || bad "vsftpd service is not running (sudo journalctl -u vsftpd -n 30)"
ss -ltn 2>/dev/null | grep -q ':21 ' && ok "port 21 is listening" || bad "port 21 is not listening"
T=setup_test_$$.txt
echo "setup-test" > "/tmp/$T"
code=$(curl -sS --max-time 15 -T "/tmp/$T" "ftp://$FTP_USER:$FTP_PASS@127.0.0.1/$T" -o /dev/null -w '%{response_code}' 2>/dev/null)
[ "$code" = "226" ] && ok "FTP login and upload (code 226)" || bad "FTP upload failed (code '$code')"
[ -f "$FTP_ROOT/$T" ] && ok "uploaded file is stored in $FTP_ROOT" || bad "file not found in $FTP_ROOT"
curl -sS --max-time 15 "ftp://$FTP_USER:$FTP_PASS@127.0.0.1/$T" -o "/tmp/$T.back" 2>/dev/null
cmp -s "/tmp/$T" "/tmp/$T.back" && ok "download is identical to the upload" || bad "download differs from upload"
rm -f "/tmp/$T" "/tmp/$T.back" "$FTP_ROOT/$T"

echo
echo "RESULT: $PASS passed, $FAIL failed"
if [ "$FAIL" = 0 ]; then
  echo "SERVER SETUP OK. Next: sudo ./set_link_ip.sh <ethernet-name> 192.168.50.2/24"
else
  echo "NOT OK: fix the [FAIL] lines first."; exit 1
fi
