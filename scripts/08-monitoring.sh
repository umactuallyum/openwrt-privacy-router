#!/bin/sh
# Lightweight security monitoring for small routers (no SIEM needed).
# Writes a persistent, size-capped event log to /root/security.log:
#   NEW DEVICE (first time a MAC gets a lease), AUTH FAILURE (SSH/LuCI),
#   LOW MEMORY (blocklist/dnsmasq exhaustion risk), VPN tunnel restarts.
# Read it with:  cat /root/security.log      (live: logread -e security -f)
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"
install -m 755 "$HERE/../files/usr/sbin/seclog" /usr/sbin/seclog
install -m 755 "$HERE/../files/usr/sbin/sec-monitor" /usr/sbin/sec-monitor
[ -s /etc/known-devices ] || awk '{print $2, $3, $4, "baseline"}' /tmp/dhcp.leases > /etc/known-devices
/usr/sbin/seclog "Security monitoring enabled; baseline of $(wc -l < /etc/known-devices) devices"
chmod 600 /root/security.log
[ -f /root/vpn-watchdog.sh ] && ! grep -q seclog /root/vpn-watchdog.sh && \
	sed -i 's|^\(  ifup .*\)$|  /usr/sbin/seclog "VPN tunnel stale, restarted"\n\1|' /root/vpn-watchdog.sh
grep -q sec-monitor /etc/crontabs/root || echo "*/5 * * * * /usr/sbin/sec-monitor" >> /etc/crontabs/root
for f in /usr/sbin/seclog /usr/sbin/sec-monitor /etc/known-devices /root/security.log; do grep -qx "$f" /etc/sysupgrade.conf || echo "$f" >> /etc/sysupgrade.conf; done
uci set system.@system[0].log_size='256'; uci commit system; /etc/init.d/log restart
/etc/init.d/cron restart
say "Done. Optional: send logs to an always-on host with  uci set system.@system[0].log_ip=<host>; uci commit system; /etc/init.d/log restart"
