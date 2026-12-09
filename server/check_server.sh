# check_server.sh - health check of the dedicated FTP server (run on laptop 2, any time).
LINK_IP=${LINK_IP:-10.53.1.200}     # server address inside the core docker network
PEER_IP=${PEER_IP:-10.53.1.1}        # UE laptop, docker bridge side (core is 10.53.1.2)
FTP_USER=ftpuser; FTP_PASS=ftppass; FTP_ROOT=/srv/ftp
PASS=0; FAIL=0
ok(){ echo "[PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "[FAIL] $1"; FAIL=$((FAIL+1)); }

systemctl is-active --quiet vsftpd && ok "vsftpd service is running" || bad "vsftpd is not running (sudo systemctl restart vsftpd)"
ss -ltn 2>/dev/null | grep -q ':21 ' && ok "port 21 is listening" || bad "port 21 is not listening"
ip -4 -br addr 2>/dev/null | grep -q "$LINK_IP" && ok "cable IP $LINK_IP is set" || bad "cable IP $LINK_IP is not set (check the dedicated-link profile: sudo nmcli connection up dedicated-link, and plug the cable)"
T=check_$$.txt
echo "check" > "/tmp/$T"
code=$(curl -sS --max-time 15 -T "/tmp/$T" "ftp://$FTP_USER:$FTP_PASS@127.0.0.1/$T" -o /dev/null -w '%{response_code}' 2>/dev/null)
[ "$code" = "226" ] && ok "FTP login and upload on this laptop (code 226)" || bad "FTP upload failed (code '$code')"
[ -f "$FTP_ROOT/$T" ] && ok "file stored in $FTP_ROOT" || bad "file not found in $FTP_ROOT"
rm -f "/tmp/$T"
curl -sS --max-time 15 -Q "DELE $T" "ftp://$FTP_USER:$FTP_PASS@127.0.0.1/" -o /dev/null 2>/dev/null
ping -c 2 -W 2 "$PEER_IP" >/dev/null 2>&1 && ok "laptop 1 ($PEER_IP) answers ping" || bad "laptop 1 ($PEER_IP) does not answer (cable plugged? port joined to the bridge? core running?)"
echo "--- info ---"
FW=$(ufw status 2>/dev/null | head -1); [ -n "$FW" ] || FW="(run with sudo to see)"
echo "firewall: $FW"
echo "storage : $(df -h "$FTP_ROOT" | awk 'NR==2{print $4" free of "$2}')   files: $(ls "$FTP_ROOT" | wc -l)"
echo
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ] && echo "SERVER OK at $LINK_IP" || echo "NOT OK: fix the [FAIL] lines"
[ "$FAIL" = 0 ]
