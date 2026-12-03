#!/bin/bash
# set_link_ip.sh - give the Ethernet port a fixed IP for the direct cable link.
# Usage:  sudo ./set_link_ip.sh <ethernet-name> <ip/prefix>
#   laptop 2 (FTP server):  sudo ./set_link_ip.sh enp3s0 192.168.50.2/24
#   laptop 1 (core+gNB+UE): sudo ./set_link_ip.sh enp3s0 192.168.50.1/24
# No gateway is set, so the internet keeps using Wi-Fi. Works with the cable unplugged.
IF=${1:-}; ADDR=${2:-}
if [ -z "$IF" ] || [ -z "$ADDR" ]; then
  echo "Usage: sudo $0 <ethernet-name> <ip/prefix>"
  echo "Your network ports:"; ip -br link
  exit 1
fi
[ "$(id -u)" = 0 ] || { echo "STOP: run with sudo"; exit 1; }
ip link show "$IF" >/dev/null 2>&1 || { echo "STOP: interface '$IF' not found. Ports:"; ip -br link; exit 1; }
command -v nmcli >/dev/null 2>&1 || { echo "STOP: NetworkManager (nmcli) not found"; exit 1; }
CON=dedicated-link
nmcli -t -f NAME connection show | grep -qx "$CON" && nmcli connection delete "$CON" >/dev/null
nmcli connection add type ethernet ifname "$IF" con-name "$CON" \
      ipv4.method manual ipv4.addresses "$ADDR" ipv4.never-default yes ipv6.method disabled >/dev/null \
  || { echo "STOP: could not create the connection"; exit 1; }
nmcli connection up "$CON" >/dev/null 2>&1 \
  && echo "IP is active now." \
  || echo "Cable not connected yet? The IP will be applied automatically when the cable is plugged in."
echo "--- check ---"
ip -br addr show "$IF"
