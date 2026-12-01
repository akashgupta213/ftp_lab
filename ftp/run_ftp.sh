#!/bin/bash
# Start the FTP server container on the core's Docker network and verify it.
NET=docker_ran
IP=${IP:-10.53.1.20}
NAME=ftp_server
CORE_IP=${CORE_IP:-10.53.1.2}
IMG=ftp_n6
DATA=${DATA:-$HOME/ftp_data}
PASS=0; FAIL=0
ok(){ echo "[PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "[FAIL] $1"; FAIL=$((FAIL+1)); }

echo "== 0. Prerequisites =="
if ! sudo docker ps --format '{{.Names}}' | grep -qx open5gs_5gc; then
  echo "STOP: core container open5gs_5gc is not running. Start the core first."; exit 1
fi
if ! sudo docker network inspect "$NET" >/dev/null 2>&1; then
  echo "STOP: Docker network $NET not found."; exit 1
fi
if ! sudo docker image inspect "$IMG" >/dev/null 2>&1; then
  echo "STOP: image $IMG not found. Build it: cd ~/ftp_lab && sudo docker build -t $IMG ."; exit 1
fi
echo "OK: core is running, network $NET exists, image $IMG exists"

echo "== 1. Storage folder =="
mkdir -p "$DATA" && chmod 777 "$DATA"
ls -ld "$DATA"

echo "== 2. Start container $NAME at $IP =="
sudo docker rm -f "$NAME" >/dev/null 2>&1
if ! sudo docker run -d --name "$NAME" --network "$NET" --ip "$IP" \
     --cap-add NET_ADMIN -v "$DATA:/srv/ftp" "$IMG"; then
  echo "STOP: docker run failed, see the message above."; exit 1
fi
sleep 3

echo "== 2b. Return route: UE subnet 10.45.0.0/16 via core $CORE_IP =="
if ! sudo docker exec "$NAME" ip route replace 10.45.0.0/16 via "$CORE_IP"; then
  echo "STOP: could not add the return route inside $NAME."; exit 1
fi
echo "route added"

echo "== 3. Verify =="
if [ "$(sudo docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = "true" ]; then
  ok "container is running"
else
  bad "container is not running (see: sudo docker logs $NAME)"
fi
if sudo docker exec "$NAME" ip -br addr 2>/dev/null | grep -q "$IP"; then
  ok "container has IP $IP"
else
  bad "container does not have IP $IP"
fi
if sudo docker top "$NAME" 2>/dev/null | grep -q vsftpd; then
  ok "vsftpd process is running"
else
  bad "vsftpd process not found"
fi
if sudo docker exec "$NAME" ss -ltn 2>/dev/null | grep -q ':21 '; then
  ok "port 21 is listening"
else
  bad "port 21 is not listening"
fi
if sudo docker exec "$NAME" ip route 2>/dev/null | grep -q "10.45.0.0/16 via $CORE_IP"; then
  ok "return route 10.45.0.0/16 via $CORE_IP is set"
else
  bad "return route to the UE subnet is missing"
fi
if sudo docker exec "$NAME" ping -c 1 -W 2 "$CORE_IP" >/dev/null 2>&1; then
  ok "FTP server can reach the core ($CORE_IP)"
else
  bad "FTP server cannot ping the core ($CORE_IP)"
fi
T=verify_$$.txt
echo "verify" > "/tmp/$T"
code=$(curl -sS --max-time 15 -T "/tmp/$T" "ftp://ftpuser:ftppass@$IP/$T" -o /dev/null -w '%{response_code}')
if [ "$code" = "226" ]; then ok "FTP login and upload (code 226)"; else bad "FTP upload failed (code '$code')"; fi
if curl -sS --max-time 15 "ftp://ftpuser:ftppass@$IP/" | grep -q "$T"; then
  ok "file is listed by the server"
else
  bad "file not listed by the server"
fi
if [ -f "$DATA/$T" ]; then ok "file stored in $DATA (persistent)"; else bad "file not found in $DATA"; fi
rm -f "/tmp/$T" "$DATA/$T"

echo
echo "RESULT: $PASS passed, $FAIL failed"
if [ "$FAIL" = "0" ]; then echo "FTP SERVER OK at $IP"; else echo "NOT OK: fix the [FAIL] lines (sudo docker logs $NAME may help)"; fi
