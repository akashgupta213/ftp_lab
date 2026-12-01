#!/bin/bash
# Timed FTP upload + download through the UE tunnel, with tunnel counters and checksums.
# Usage: ~/ftp_lab/t5g.sh <file> [more files...]
FTP_IP=${FTP_IP:-10.53.1.20}
UE_IF=${UE_IF:-oaitun_ue1}
DATA=${DATA:-$HOME/ftp_data}
DL=${DL:-$HOME/ftp_dl}
LOG=${LOG:-$HOME/ftp_results.txt}
[ $# -ge 1 ] || { echo "Usage: $0 <file> [file...]"; exit 1; }
[ -d "/sys/class/net/$UE_IF" ] || { echo "STOP: interface $UE_IF not found. Is the UE running?"; exit 1; }
mkdir -p "$DL"

speed() { awk -v s="$1" -v t="$2" -v d="$3" 'BEGIN{
  if (t<=0 || s<=0) { printf "%s: FAILED (no data transferred)\n", d; exit }
  printf "%s: %.2f MB in %.2f s = %.2f Mbit/s\n", d, s/1e6, t, s*8/t/1e6 }'; }
cnt() { cat "/sys/class/net/$UE_IF/statistics/$1_bytes"; }

for f in "$@"; do
  [ -f "$f" ] || { echo "STOP: $f not found"; continue; }
  n=$(basename "$f")
  {
  echo "=== $(date '+%F %T')  file=$n  size=$(stat -c %s "$f") bytes  via $UE_IF -> $FTP_IP ==="
  tx0=$(cnt tx)
  r=$(curl -s --interface "$UE_IF" --connect-timeout 15 --max-time 900 -T "$f" \
      "ftp://ftpuser:ftppass@$FTP_IP/$n" -w '%{size_upload} %{time_total}' -o /dev/null)
  speed $r "UPLOAD   (UE -> server)"
  tx1=$(cnt tx); rx1=$(cnt rx)
  echo "  tunnel TX grew by $((tx1-tx0)) bytes (should be about the file size)"
  r=$(curl -s --interface "$UE_IF" --connect-timeout 15 --max-time 900 \
      "ftp://ftpuser:ftppass@$FTP_IP/$n" -o "$DL/5g_$n" -w '%{size_download} %{time_total}')
  speed $r "DOWNLOAD (server -> UE)"
  rx2=$(cnt rx)
  echo "  tunnel RX grew by $((rx2-rx1)) bytes (should be about the file size)"
  a=$(sha256sum < "$f" | cut -d' ' -f1)
  b=$(sha256sum < "$DATA/$n" 2>/dev/null | cut -d' ' -f1)
  c=$(sha256sum < "$DL/5g_$n" 2>/dev/null | cut -d' ' -f1)
  if [ "$a" = "$b" ] && [ "$a" = "$c" ]; then echo "  INTEGRITY: OK (original, server copy and downloaded copy match)"
  else echo "  INTEGRITY: MISMATCH or file missing -> do not trust this result"; fi
  echo
  } 2>&1 | tee -a "$LOG"
done
echo "Results are also saved in $LOG"
