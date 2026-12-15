#!/bin/sh
# Read-only status/audit. Never prints keys or passwords. Safe to share the output,
# but check it first: it does show your WAN IP.
r() { printf '\n## %s\n' "$*"; }
r "Firmware";   grep DISTRIB_DESCRIPTION /etc/openwrt_release; free | awk 'NR==2{printf "RAM free/avail: %s/%s kB\n",$4,$7}'; df -h /overlay | tail -1
r "VPN client"; for i in $(wg show interfaces); do echo "$i: $(wg show $i latest-handshakes | awk '{print $2}' | while read t; do [ "$t" -gt 0 ] && echo "$(( $(date +%s) - t ))s since handshake" || echo "no handshake"; done | head -1)"; done
r "Default route (should be the VPN interface)"; ip route show default
r "Kill switch: zone forwardings"; for s in $(uci show firewall | grep "=forwarding$" | cut -d= -f1); do echo "$(uci -q get $s.src) -> $(uci -q get $s.dest)"; done
echo "(lan/wlan/guest/remote must ONLY point to vpn; a 'lan -> wan' line means NO kill switch)"
r "pbr policies"; for s in $(uci show pbr | grep "=policy$" | cut -d= -f1); do echo "$(uci -q get $s.name): $(uci -q get $s.src_addr)$(uci -q get $s.src_port) -> $(uci -q get $s.interface)"; done
r "WG server reply rule"; ip rule | grep -i sport || echo "none (only needed with 04-wg-server.sh)"
r "Open to the internet (input_wan accepts)"; nft list chain inet fw4 input_wan 2>/dev/null | grep accept | sed 's/counter packets [0-9]* bytes [0-9]* //'
r "Port forwards"; nft list chain inet fw4 dstnat_wan 2>/dev/null | grep -c dnat | sed 's/^/dnat rules: /'
r "DNS"; uci -q get dhcp.@dnsmasq[0].server; echo "noresolv=$(uci -q get dhcp.@dnsmasq[0].noresolv) rebind_protection=$(uci -q get dhcp.@dnsmasq[0].rebind_protection)"
uci show firewall | grep -E "name='.*(Force-DNS|DoT|DoH).*'" | cut -d= -f2
r "Ad blocking"; logread | grep "adblock-lean: New blocklist" | tail -1
for d in doubleclick.net googleadservices.com dns.google use-application-dns.net google.com; do printf '%-26s ' $d; nslookup -type=a $d 127.0.0.1 2>&1 | grep -qE "NXDOMAIN|Address: 0\.0\.0\.0$" && echo BLOCKED || echo resolves; done
r "Wi-Fi"; for s in $(uci show wireless | grep "=wifi-iface$" | cut -d= -f1); do echo "$(uci -q get $s.ssid) -> net=$(uci -q get $s.network) enc=$(uci -q get $s.encryption) pmf=$(uci -q get $s.ieee80211w) isolate=$(uci -q get $s.isolate) keylen=$(uci -q get $s.key | tr -d '\n' | wc -c) disabled=$(uci -q get $s.disabled)"; done
r "SSH"; uci show dropbear | grep -E "PasswordAuth|Interface"; echo "authorized keys: $(grep -c . /etc/dropbear/authorized_keys 2>/dev/null)"
r "Files in /root (old backups hold secrets)"; ls /root
r "DHCP clients"; awk '{print $3, $4}' /tmp/dhcp.leases
