#!/bin/bash
# Every few seconds: ping the FTP server through the UE tunnel and log CPU usage.
IFACE=${IFACE:-oaitun_ue1}; TARGET=${TARGET:-10.53.1.20}
while true; do
  t=$(date +%T)
  if ping -I "$IFACE" -c 1 -W 2 "$TARGET" >/dev/null 2>&1; then p=OK; else p=FAIL; fi
  snap=$(top -b -n 2 -d 1 -o %CPU | awk '/^top -/{buf=""} {buf=buf $0 "\n"} END{printf "%s", buf}')
  idle=$(echo "$snap" | grep -m1 '^%Cpu' | grep -o '[0-9.]* id' | cut -d' ' -f1)
  procs=$(echo "$snap" | awk '/PID +USER/{f=1;next} f&&n<3{printf "%s=%s%% ",$12,$9;n++}')
  echo "$t ping=$p cpu_idle=${idle}% top: $procs"
  sleep "${INTERVAL:-5}"
done
