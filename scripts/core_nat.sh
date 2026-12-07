#!/bin/bash
# core_nat.sh - run on laptop 1, as root, AFTER the core is up (and again after every core restart):
#     sudo ./core_nat.sh [server-ip]          (default server: 192.168.50.2)
# Why: the UE runs on this same laptop, so its address 10.45.x.x is "local" here. Traffic leaving the
# core with that source address would be dropped by this laptop, and answers could never come back.
# Fix: the core container rewrites the source to its own address (NAT). Docker then NATs it again
# onto the cable. Nothing is installed inside the container (the rule is added from the host).
CORE=${CORE:-open5gs_5gc}
UE_NET=${UE_NET:-10.45.0.0/16}
SERVER=${1:-192.168.50.2}

[ "$(id -u)" = 0 ] || { echo "STOP: run with sudo:  sudo $0"; exit 1; }
command -v iptables >/dev/null 2>&1 || { echo "STOP: iptables is not installed on this laptop"; exit 1; }
command -v nsenter  >/dev/null 2>&1 || { echo "STOP: nsenter is not installed on this laptop"; exit 1; }
docker ps --format '{{.Names}}' | grep -qx "$CORE" || { echo "STOP: core container $CORE is not running (start the core first)"; exit 1; }
PID=$(docker inspect -f '{{.State.Pid}}' "$CORE" 2>/dev/null)
[ -n "$PID" ] && [ "$PID" != 0 ] || { echo "STOP: cannot find the process id of $CORE"; exit 1; }
NS="nsenter -t $PID -n"

echo "== 1. Forwarding on (this laptop and inside the core) =="
sysctl -w net.ipv4.ip_forward=1 >/dev/null
$NS sysctl -w net.ipv4.ip_forward=1 >/dev/null
echo "this laptop: $(cat /proc/sys/net/ipv4/ip_forward)   core: $($NS cat /proc/sys/net/ipv4/ip_forward)"

echo "== 2. NAT rule inside the core for $UE_NET =="
# The core container may hold rules made natively with nft. "iptables -C/-S" cannot read such a chain
# (it says "incompatible, use nft tool"), so the check and the listing use nft when it is installed.
NFT=$(command -v nft 2>/dev/null)
rule_present() {
  if [ -n "$NFT" ]; then
    $NS nft list chain ip nat POSTROUTING 2>/dev/null | grep -F "saddr $UE_NET" | grep -q masquerade
  else
    $NS iptables -t nat -C POSTROUTING -s "$UE_NET" ! -o ogstun -j MASQUERADE 2>/dev/null
  fi
}
if rule_present; then
  echo "rule already present"
else
  $NS iptables -t nat -A POSTROUTING -s "$UE_NET" ! -o ogstun -j MASQUERADE \
    || { echo "STOP: could not add the NAT rule"; exit 1; }
  if rule_present || [ -z "$NFT" ]; then echo "rule added"; else echo "STOP: rule was added but cannot be seen; check with: nsenter -t $PID -n nft list ruleset"; exit 1; fi
fi
if [ -n "$NFT" ]; then
  $NS nft list chain ip nat POSTROUTING 2>&1 | grep -v '^# Warning'
else
  $NS iptables -t nat -S POSTROUTING 2>&1
fi

echo "== 3. Route from the core to the server =="
$NS ip route get "$SERVER"

echo
echo "DONE. Test from the UE:  ping -I oaitun_ue1 -c 3 $SERVER"
