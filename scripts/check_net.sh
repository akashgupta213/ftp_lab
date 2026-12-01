#!/bin/bash
# Prints every IP (UE, gNB, core, FTP) and runs every ping between them.
# Run after: core, gNB, UE and the FTP server are all up.
UE_IF=${UE_IF:-oaitun_ue1}
FTP=${FTP:-ftp_server}
CORE=${CORE:-open5gs_5gc}
NET=${NET:-docker_ran}
UPF_IP=${UPF_IP:-10.45.1.1}
GNB_CFG=${GNB_CFG:-$HOME/ocudu/build/apps/gnb/gnb_zmq.yaml}
P=0; F=0
ok(){ echo "  [PASS] $1"; P=$((P+1)); }
bad(){ echo "  [FAIL] $1"; F=$((F+1)); }
t(){ local l=$1; shift; if "$@" >/dev/null 2>&1; then ok "$l"; else bad "$l"; fi; }
dip(){ sudo docker inspect -f "{{(index .NetworkSettings.Networks \"$NET\").IPAddress}}" "$1" 2>/dev/null; }
rd(){ cat /sys/class/net/"$UE_IF"/statistics/"$1" 2>/dev/null || echo 0; }

echo "== 1. IP addresses =="
UE_IP=$(ip -4 -o addr show "$UE_IF" 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
CORE_IP=$(dip "$CORE"); FTP_IP=$(dip "$FTP")
echo "  UE   ($UE_IF): ${UE_IP:-NONE}"
echo "  core ($CORE): ${CORE_IP:-NONE}"
echo "  FTP  ($FTP): ${FTP_IP:-NONE}"
echo "  gNB  (addresses in $GNB_CFG):"
grep -nE '^[[:space:]]*(bind_)?addr:' "$GNB_CFG" 2>/dev/null | sed 's/^/    /' || echo "    (config not found)"

echo "== 2. UE <-> gNB (ZMQ radio link, no IP: checks processes and ports) =="
t "gNB process is running" pgrep -f "[g]nb -c"
t "UE process is running"  pgrep -f "[n]r-uesoftmodem"
t "ZMQ port 4556 listening (gNB side)" bash -c "ss -ltn | grep -q ':4556 '"
t "ZMQ port 4557 listening (UE side)"  bash -c "ss -ltn | grep -q ':4557 '"
[ -n "$UE_IP" ] && ok "UE attached to the network (tunnel IP $UE_IP)" || bad "UE has no IP on $UE_IF (not attached)"

echo "== 3. gNB <-> core (NG link: host reaches the core container) =="
t "host -> core $CORE_IP" ping -c 2 -W 2 "$CORE_IP"

echo "== 4. core <-> FTP server =="
t "FTP -> core $CORE_IP" sudo docker exec "$FTP" ping -c 2 -W 2 "$CORE_IP"
if sudo docker exec "$CORE" sh -c 'command -v ping' >/dev/null 2>&1; then
  t "core -> FTP $FTP_IP" sudo docker exec "$CORE" ping -c 2 -W 2 "$FTP_IP"
else
  echo "  [skip] core -> FTP (ping is not installed in the core container; FTP -> core above covers the path)"
fi

echo "== 5. UE <-> core =="
t "UE -> UPF $UPF_IP (through the tunnel)"   ping -I "$UE_IF" -c 2 -W 3 "$UPF_IP"
t "UE -> core $CORE_IP (through the tunnel)" ping -I "$UE_IF" -c 2 -W 3 "$CORE_IP"

echo "== 6. UE <-> FTP server (must cross the 5G tunnel) =="
N=5; tx0=$(rd tx_packets); rx0=$(rd rx_packets)
ping -I "$UE_IF" -c $N -W 3 "$FTP_IP" >/dev/null 2>&1; rc=$?
tx1=$(rd tx_packets); rx1=$(rd rx_packets)
echo "  $UE_IF packets: tx +$((tx1-tx0)), rx +$((rx1-rx0))"
if [ $rc -eq 0 ] && [ $((tx1-tx0)) -ge $N ] && [ $((rx1-rx0)) -ge $N ]; then
  ok "UE -> FTP $FTP_IP (traffic really crossed $UE_IF)"
else
  bad "UE -> FTP $FTP_IP (ping failed or traffic did not cross $UE_IF)"
fi
t "FTP -> UE ${UE_IP:-?} (return route)" sudo docker exec "$FTP" ping -c 2 -W 2 "${UE_IP:-0.0.0.0}"

echo
echo "RESULT: $P passed, $F failed"
if [ "$F" = 0 ]; then echo "ALL OK. Now run: ~/ftp_lab/scripts/t5g.sh <file>"; else echo "NOT OK: fix the [FAIL] lines first."; fi
[ "$F" = 0 ]
