#!/bin/sh
last=$(wg show nordvpn latest-handshakes 2>/dev/null | awk '{print $2}')
now=$(date +%s)
if [ -z "$last" ] || [ $((now - last)) -gt 180 ]; then
  logger -t vpn-watchdog "Tunnel stale, restarting"
  ifup nordvpn
fi
