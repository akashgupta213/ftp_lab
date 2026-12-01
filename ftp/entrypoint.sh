#!/bin/bash
# Runs inside the FTP container.
if [ -n "$CORE_IP" ]; then
  # return path: replies to UE addresses (10.45.x.x) must go back through the 5G core
  if ! ip route replace 10.45.0.0/16 via "$CORE_IP"; then
    echo "ERROR: could not add return route via $CORE_IP (container needs --cap-add NET_ADMIN and must share the core's network)"
    exit 1
  fi
  echo "return route added: 10.45.0.0/16 via $CORE_IP"
fi
: > /var/log/vsftpd.log
tail -F /var/log/vsftpd.log &
exec vsftpd /etc/vsftpd.conf
