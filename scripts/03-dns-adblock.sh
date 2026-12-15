#!/bin/sh
# DNS that can't be bypassed + router-wide ad/tracker blocking.
#  1. Every network: DNS (port 53) to any server is redirected to the router (DNAT).
#  2. DNS-over-TLS / DNS-over-QUIC (port 853) is rejected.
#  3. DNS-over-HTTPS: well-known resolver *hostnames* are blocked by the HaGeZi DoH list,
#     and well-known resolver *IPs* are blocked on port 443 (for apps that hardcode IPs).
#  4. adblock-lean loads HaGeZi lists into dnsmasq; blocked names get NXDOMAIN.
#  5. use-application-dns.net is blocked, which tells Firefox to turn its DoH off.
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"

# ------- Settings: set these in settings.env (repo root); defaults below -------
ZONES="${ZONES:-lan wlan guest iot tv}"     # 'remote' is added later by 04-wg-server.sh
# Lists. On 128 MB routers keep the total under ~250k entries.
#  hagezi:pro     balanced ads/trackers/malware (~200k)   <- recommended base
#  hagezi:pro.plus  more aggressive (~250k+)  | hagezi:light  small (~70k)
#  hagezi:doh     DNS-over-HTTPS resolvers (stops devices bypassing the blocker)
#  hagezi:native.<vendor>  device telemetry: roku apple winoffice amazon samsung lgwebos xiaomi tiktok
#  hagezi:tif.mini  threat intel (~125k) - only if you have >=256 MB RAM
BLOCK_LISTS="${BLOCK_LISTS:-hagezi:pro hagezi:doh hagezi:native.roku hagezi:native.apple hagezi:native.winoffice}"
# --------------------------------------------

say "Force all DNS to the router, block DoT/DoQ"
for z in $ZONES; do
	[ -n "$(zone_sec "$z")" ] || continue   # zone not created (e.g. SPLIT_MAIN_WIFI=0)
	uci set firewall.d_$z=redirect
	uci set firewall.d_$z.name="$z-Force-DNS"
	uci set firewall.d_$z.src="$z"
	uci set firewall.d_$z.src_dport='53'
	uci set firewall.d_$z.proto='tcp udp'
	uci set firewall.d_$z.target='DNAT'
	uci set firewall.b_dot_$z=rule
	uci set firewall.b_dot_$z.name="Block-DoT-$z"
	uci set firewall.b_dot_$z.src="$z"
	uci set firewall.b_dot_$z.dest='*'
	uci set firewall.b_dot_$z.proto='tcp udp'
	uci set firewall.b_dot_$z.dest_port='853'
	uci set firewall.b_dot_$z.target='REJECT'
done

say "Block DoH to well-known resolver IPs"
uci -q delete firewall.r_block_doh_ip || true
uci set firewall.r_block_doh_ip=rule
uci set firewall.r_block_doh_ip.name='Block-DoH-known-IPs'
uci set firewall.r_block_doh_ip.src='*'
uci set firewall.r_block_doh_ip.dest='*'
uci set firewall.r_block_doh_ip.proto='tcp udp'
uci set firewall.r_block_doh_ip.dest_port='443'
uci set firewall.r_block_doh_ip.family='ipv4'
for ip in 1.1.1.1 1.0.0.1 1.1.1.2 1.0.0.2 1.1.1.3 1.0.0.3 8.8.8.8 8.8.4.4 \
          9.9.9.9 149.112.112.112 9.9.9.11 149.112.112.11 94.140.14.14 94.140.15.15 \
          208.67.222.222 208.67.220.220 45.90.28.0 45.90.30.0 185.228.168.9 185.228.169.9 \
          76.76.2.0 76.76.10.0; do
	uci add_list firewall.r_block_doh_ip.dest_ip="$ip"
done
uci set firewall.r_block_doh_ip.target='REJECT'
uci commit firewall
fw4 check
/etc/init.d/firewall reload >/dev/null 2>&1

say "dnsmasq privacy defaults"
uci set dhcp.@dnsmasq[0].rebind_protection='1'   # blocks DNS-rebinding attacks
uci set dhcp.@dnsmasq[0].domainneeded='1'
uci set dhcp.@dnsmasq[0].boguspriv='1'
uci -q delete dhcp.@dnsmasq[0].logqueries || true  # don't log what people look up
uci commit dhcp

say "adblock-lean"
if [ ! -x /etc/init.d/adblock-lean ]; then
	uclient-fetch https://raw.githubusercontent.com/lynxthecat/adblock-lean/master/abl-install.sh -O /tmp/abl-install.sh
	echo ">>> The installer will ask a few questions. Accept the automated setup and the 'pro' preset."
	sh /tmp/abl-install.sh -v release
fi
CFG=/etc/adblock-lean/config
[ -f "$CFG" ] || { echo "adblock-lean config missing - run: service adblock-lean setup"; exit 1; }
sed -i "s|^raw_block_lists=.*|raw_block_lists=\"$BLOCK_LISTS\"|" "$CFG"
# Our own additions. HaGeZi Pro intentionally allows Google's main ad domains
# (so 'sponsored' search results still open); we block them anyway.
cp "$HERE/../files/etc/adblock-lean/blocklist" /etc/adblock-lean/blocklist
grep -q "^/etc/adblock-lean/" /etc/sysupgrade.conf || echo /etc/adblock-lean/ >> /etc/sysupgrade.conf
/etc/init.d/adblock-lean enable
/etc/init.d/adblock-lean start
logread | grep adblock-lean | tail -3

say "Test"
for d in doubleclick.net googleadservices.com dns.google use-application-dns.net google.com; do
	printf '%-26s ' "$d"
	nslookup -type=a "$d" 127.0.0.1 2>&1 | grep -qE "NXDOMAIN|Address: 0\.0\.0\.0$" && echo BLOCKED || echo resolves
done
free | head -2
