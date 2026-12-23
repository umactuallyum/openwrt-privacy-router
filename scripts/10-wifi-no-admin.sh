#!/bin/sh
# Wi-Fi clients cannot reach the router itself (LuCI, SSH, ping, ...), on ANY network,
# including Main. They keep DHCP and DNS; only Main Wi-Fi also keeps the WireGuard port
# (never Guest, IoT or TV). Internet is unaffected.
# Manage the router from a wired (Ethernet) device afterwards.
#
# How: Main Wi-Fi shares br-lan with the Ethernet ports, so an IP rule can't tell them
# apart. A bridge-family nftables hook sees the real port (phyX-apY), sets a mark bit,
# and fw4's input chain refuses marked traffic except DHCP/DNS (+ WireGuard from Main).
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"

WG_PORT="${WG_PORT:-51821}"     # phone WireGuard server port (step 04)
# Bridge that carries Main Wi-Fi: br-wlan when split (step 02), otherwise br-lan
if [ "${SPLIT_MAIN_WIFI:-1}" = 1 ]; then MAIN_BR=br-wlan; else MAIN_BR=br-lan; fi
MARK="${WIFI_MARK:-0x01000000}" # pbr uses 0x00ff0000, so this bit is free

TAG=/usr/share/nftables.d/ruleset-post/40-wifi-tag.nft
RULES=/usr/share/nftables.d/chain-pre/input/40-wifi-no-admin.nft

require_wired

say "Installing bridge-family nftables support"
need_pkgs kmod-nft-bridge

say "Writing rules"
{
	echo "# Tag frames arriving from Wi-Fi AP interfaces (nft only allows a trailing '*')."
	echo "table bridge wifitag"
	echo "delete table bridge wifitag"
	echo "table bridge wifitag {"
	echo "	chain input {"
	echo "		type filter hook input priority -200; policy accept;"
	for phy in $(ls /sys/class/ieee80211 2>/dev/null || echo "phy0 phy1"); do
		echo "		iifname \"$phy-ap*\" meta mark set meta mark | $MARK"
	done
	echo "	}"
	echo "}"
} > "$TAG"
mkdir -p "$(dirname "$RULES")"
cat > "$RULES" <<EOF
meta mark & $MARK == $MARK ct state established,related accept comment "wifi: replies"
meta mark & $MARK == $MARK udp dport { 53, 67 } accept comment "wifi: DNS DHCP"
iifname "$MAIN_BR" meta mark & $MARK == $MARK udp dport $WG_PORT accept comment "wifi: WireGuard, Main only"
meta mark & $MARK == $MARK tcp dport 53 accept comment "wifi: DNS over TCP"
meta mark & $MARK == $MARK counter reject with icmpx admin-prohibited comment "wifi: no router access"
EOF
for f in "$TAG" "$RULES"; do grep -qx "$f" /etc/sysupgrade.conf || echo "$f" >> /etc/sysupgrade.conf; done

if ! fw4 check >/dev/null 2>&1; then
	rm -f "$TAG" "$RULES"; sed -i "\|40-wifi-|d" /etc/sysupgrade.conf
	echo "fw4 check failed - rules removed, nothing changed."; exit 1
fi
fw4 reload 2>&1 | grep -v '^\[!\]' || true
nft list chain inet fw4 input | grep 'wifi:' | sed 's/^\s*//'
echo "Done. Test from a phone on Wi-Fi: http://192.168.1.1 must fail, websites must load."
echo "Undo: rm $TAG $RULES && fw4 reload"
