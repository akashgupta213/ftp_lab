#!/bin/bash
# sweep.sh - automatic bandwidth x MCS sweep: OCUDU gNB + OAI UE (ZMQ) + FTP download test
# Originals are never touched. It only writes sweep_gnb.yaml and sweep_ue.conf.
GNB_DIR=${GNB_DIR:-$HOME/ocudu/build/apps/gnb}
UE_DIR=${UE_DIR:-$HOME/openairinterface5g/cmake_targets/ran_build/build}
GNB_TPL=${GNB_TPL:-gnb_zmq_perf.yaml}
UE_TPL=${UE_TPL:-oaiue_zmq.conf}
BWS=${BWS:-"20 40 80 100"}
MCS_MIN=${MCS_MIN:-10}; MCS_MAX=${MCS_MAX:-27}; MCS_FALLBACK=${MCS_FALLBACK:-4}
PASS_S=${PASS_S:-30}
FTP_IP=${FTP_IP:-10.53.1.20}; UE_IF=${UE_IF:-oaitun_ue1}
UE_C=${UE_C:-3489420000}
SRC=${SRC:-$HOME/Downloads/testfile-1mb.bin}
DATA=${DATA:-$HOME/ftp_data}
OUT=${OUT:-$HOME/sweep_$(date +%Y%m%d_%H%M%S)}
SIM=${SIM:-0}
CSV=$OUT/results.csv
declare -A BEST

params(){ case $1 in
  20)  R=51;  SR=23.04;  E=1;;
  40)  R=106; SR=46.08;  E=1;;
  80)  R=217; SR=122.88; E=0;;
  100) R=273; SR=122.88; E=0;;
  *) echo "unsupported bandwidth $1 (use 20 40 80 100)"; exit 1;;
esac; }

killall_(){ sudo pkill -9 -f "[n]r-uesoftmodem" 2>/dev/null; sudo pkill -9 -f "[g]nb -c" 2>/dev/null; sleep 2; }
trap 'echo; echo "interrupted - stopping gNB/UE"; killall_; exit 1' INT TERM

gen_cfgs(){ # bw mcs
  local bw=$1 mcs=$2; params "$bw"
  sed -E -e "s/^([[:space:]]*srate:[[:space:]]*).*/\1${SR}/" \
         -e "s/^([[:space:]]*channel_bandwidth_MHz:[[:space:]]*).*/\1${bw}/" \
         -e "s/^([[:space:]]*max_ue_mcs:[[:space:]]*).*/\1${mcs}/" \
         "$GNB_DIR/$GNB_TPL" > "$GNB_DIR/sweep_gnb.yaml"
  sed -E -e "s/^([[:space:]]*r[[:space:]]*=[[:space:]]*)[0-9]+/\1${R}/" \
         -e "s/^([[:space:]]*E[[:space:]]*=[[:space:]]*)[0-9]+/\1${E}/" \
         "$UE_DIR/$UE_TPL" > "$UE_DIR/sweep_ue.conf"
}

check_cfgs(){ # verify that sed really changed every field
  gen_cfgs 100 20
  local ok=1
  grep -Eq "^[[:space:]]*srate:[[:space:]]*122.88"          "$GNB_DIR/sweep_gnb.yaml" || { echo "template: 'srate:' line not found in $GNB_TPL"; ok=0; }
  grep -Eq "^[[:space:]]*channel_bandwidth_MHz:[[:space:]]*100" "$GNB_DIR/sweep_gnb.yaml" || { echo "template: 'channel_bandwidth_MHz:' line not found in $GNB_TPL"; ok=0; }
  grep -Eq "^[[:space:]]*max_ue_mcs:[[:space:]]*20"          "$GNB_DIR/sweep_gnb.yaml" || { echo "template: 'max_ue_mcs:' line not found in $GNB_TPL"; ok=0; }
  grep -Eq "^[[:space:]]*r[[:space:]]*=[[:space:]]*273"      "$UE_DIR/sweep_ue.conf"   || { echo "UE template: 'r = <number>' line not found in $UE_TPL"; ok=0; }
  grep -Eq "^[[:space:]]*E[[:space:]]*=[[:space:]]*0"        "$UE_DIR/sweep_ue.conf"   || { echo "UE template: 'E = <number>' line not found in $UE_TPL"; ok=0; }
  [ $ok = 1 ] || { echo "STOP: paste: grep -nE '(^|[^A-Za-z_])(r|E)[ ]*=' $UE_DIR/$UE_TPL"; exit 1; }
}

mbps(){ awk -v b="$1" -v t="$2" 'BEGIN{ if (t>0 && b>0) printf "%.2f", b*8/t/1e6; else printf "0.00" }'; }

sim_one(){ # fake results, only to test the logic
  local bw=$1 mcs=$2 thr
  case $bw in 20) thr=17;; 40) thr=19;; 80) thr=14;; 100) thr=10;; esac
  ATT=1; PNG=1; UPB=1048576; UPT=3.1; HARQ="sim"
  if [ "$mcs" -le "$thr" ]; then DLB=1048576; DLT=$(awk -v m=$mcs -v b=$bw 'BEGIN{printf "%.2f", 12-m*0.2-b*0.03}'); RLF=0
  else DLB=65160; DLT=40.0; RLF=3; fi
}

real_one(){ # bw mcs
  local bw=$1 mcs=$2 GL
  ATT=0; PNG=0; UPB=0; UPT=0; DLB=0; DLT=0; RLF=0; HARQ=""
  killall_
  gen_cfgs "$bw" "$mcs"
  GL=$(awk '/^log:/{f=1} f&&/filename:/{print $2; exit}' "$GNB_DIR/sweep_gnb.yaml"); GL=${GL:-/tmp/gnb.log}
  sudo rm -f "$GL"
  (cd "$GNB_DIR" && sudo setsid nohup stdbuf -oL ./gnb -c ./sweep_gnb.yaml >"$RD/gnb.stdout" 2>&1 &)
  for i in $(seq 1 25); do grep -aq "gNB started" "$RD/gnb.stdout" 2>/dev/null && break; sleep 1; done
  sleep 3
  (cd "$UE_DIR" && sudo setsid nohup stdbuf -oL ./nr-uesoftmodem -O ./sweep_ue.conf -C "$UE_C" >"$RD/ue.log" 2>&1 &)
  for i in $(seq 1 90); do ip -4 addr show "$UE_IF" 2>/dev/null | grep -q 'inet ' && { ATT=1; break; }; sleep 1; done
  if [ $ATT = 1 ]; then
    for i in 1 2 3 4 5 6; do ping -c 1 -W 3 -I "$UE_IF" "$FTP_IP" >/dev/null 2>&1 && { PNG=1; break; }; sleep 2; done
  fi
  if [ $PNG = 1 ]; then
    local o
    o=$(curl -sS --interface "$UE_IF" --connect-timeout 10 --max-time 40 -T "$SRC" \
        "ftp://ftpuser:ftppass@$FTP_IP/sweep_up.bin" -o /dev/null -w '%{size_upload} %{time_total}' 2>/dev/null || true)
    set -- $o; UPB=${1:-0}; UPT=${2:-0}
    o=$(curl -sS --interface "$UE_IF" --connect-timeout 10 --max-time 40 \
        "ftp://ftpuser:ftppass@$FTP_IP/testfile-1mb.bin" -o /dev/null -w '%{size_download} %{time_total}' 2>/dev/null || true)
    set -- $o; DLB=${1:-0}; DLT=${2:-0}
  fi
  sleep 5
  RLF=$(sudo cat "$GL" 2>/dev/null | grep -aEic 'RLF|radio link fail')
  HARQ=$(grep -ai 'harq' "$RD/ue.log" 2>/dev/null | grep -a 'DL' | tail -1 | tr -d '\r",' | cut -c1-110)
  sudo cp "$GL" "$RD/gnb.log" 2>/dev/null
  killall_
}

run_one(){ # bw mcs -> sets PASSED, appends one CSV row
  local bw=$1 mcs=$2
  RD=$OUT/bw${bw}_mcs${mcs}; mkdir -p "$RD"
  if [ "$SIM" = 1 ]; then sim_one "$bw" "$mcs"; else real_one "$bw" "$mcs"; fi
  local UPM DLM RES=FAIL
  UPM=$(mbps "$UPB" "$UPT"); DLM=$(mbps "$DLB" "$DLT")
  PASSED=0
  if [ "$DLB" -eq "$SIZE" ] && [ "${RLF:-0}" -eq 0 ] && awk -v t="$DLT" -v m="$PASS_S" 'BEGIN{exit !(t<=m)}'; then RES=PASS; PASSED=1; fi
  echo "$bw,$mcs,$UPB,$UPT,$UPM,$DLB,$DLT,$DLM,$RLF,$RES,$HARQ" >> "$CSV"
  printf '  BW %-3s MCS %-2s  up=%s Mbit/s  down=%s Mbit/s (%s s, %s B)  RLF=%s  -> %s\n' \
         "$bw" "$mcs" "$UPM" "$DLM" "$DLT" "$DLB" "$RLF" "$RES"
}

find_best(){ # largest MCS that passes, assuming pass/fail is monotonic in MCS
  local bw=$1 best=0 lo hi mid
  run_one "$bw" "$MCS_MIN"
  if [ $PASSED = 1 ]; then best=$MCS_MIN; lo=$((MCS_MIN+1)); hi=$MCS_MAX
  else
    run_one "$bw" "$MCS_FALLBACK"
    if [ $PASSED = 1 ]; then best=$MCS_FALLBACK; lo=$((MCS_FALLBACK+1)); hi=$((MCS_MIN-1))
    else BEST[$bw]=none; return; fi
  fi
  while [ "$lo" -le "$hi" ]; do
    mid=$(( (lo+hi)/2 )); run_one "$bw" "$mid"
    if [ $PASSED = 1 ]; then best=$mid; lo=$((mid+1)); else hi=$((mid-1)); fi
  done
  BEST[$bw]=$best
}

# ---------- start ----------
mkdir -p "$OUT"
echo "bw_MHz,mcs,up_bytes,up_s,up_Mbps,down_bytes,down_s,down_Mbps,rlf_lines,result,dl_harq_last" > "$CSV"
if [ "$SIM" = 1 ]; then
  SIZE=1048576; echo "*** SIM MODE: fake results, nothing is started ***"
else
  sudo -v || exit 1
  sudo docker ps --format '{{.Names}}' | grep -qx open5gs_5gc || { echo "STOP: core open5gs_5gc is not running"; exit 1; }
  sudo docker ps --format '{{.Names}}' | grep -qx ftp_server   || { echo "STOP: ftp_server is not running (run ~/ftp_lab/run_ftp.sh)"; exit 1; }
  [ -f "$GNB_DIR/$GNB_TPL" ] || { echo "STOP: $GNB_DIR/$GNB_TPL not found"; exit 1; }
  [ -f "$UE_DIR/$UE_TPL" ]   || { echo "STOP: $UE_DIR/$UE_TPL not found"; exit 1; }
  [ -f "$SRC" ] || { echo "STOP: test file $SRC not found"; exit 1; }
  SIZE=$(stat -c %s "$SRC")
  cp -f "$SRC" "$DATA/testfile-1mb.bin" && chmod 644 "$DATA/testfile-1mb.bin"
  check_cfgs
fi
echo "Output folder: $OUT"
echo "Bandwidths: $BWS | MCS $MCS_MIN..$MCS_MAX | pass = full download in <= ${PASS_S}s and no RLF"
for bw in $BWS; do
  echo "== Bandwidth $bw MHz =="
  find_best "$bw"
  echo "   best MCS for $bw MHz: ${BEST[$bw]}"
done
[ "$SIM" = 1 ] || killall_

echo; echo "================ SUMMARY ================"
printf '%-10s %-9s %-14s\n' "BW(MHz)" "bestMCS" "down(Mbit/s)"
for bw in $BWS; do
  m=${BEST[$bw]}; sp="-"
  [ "$m" != none ] && sp=$(awk -F, -v b="$bw" -v m="$m" '$1==b && $2==m && $10=="PASS"{print $8}' "$CSV" | tail -1)
  printf '%-10s %-9s %-14s\n' "$bw" "$m" "$sp"
done
echo
echo "Fastest passing run:"
awk -F, 'NR>1 && $10=="PASS" && $8+0>m {m=$8+0; l=$1" MHz, MCS "$2", "$8" Mbit/s down"} END{print (l?l:"none passed")}' "$CSV"
echo "Full table: $CSV   (logs of every run: $OUT/bw*_mcs*/)"
echo "Note: 1 MB runs are short, so speeds are rough. Confirm the winner with a 10 MB / 100 MB transfer."
