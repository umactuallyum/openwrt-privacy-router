#!/bin/sh
# Guest / IoT / TV networks, each with its own Wi-Fi, subnet and firewall zone.
#   guest -> internet through the VPN (kill switch), client isolation
#   iot   -> internet directly through your ISP (VPN bypass), client isolation
#   tv    -> internet directly through your ISP (VPN bypass)
#   wlan  -> Main Wi-Fi moved off the Ethernet bridge (SPLIT_MAIN_WIFI=1): internet
#            through the VPN like Main, but no router admin and no access to wired devices
# None of them can reach the wired LAN or the router's admin page/SSH; they may only
# use the router for DHCP and DNS.
# The VPN bypass uses the 'pbr' package (policy-based routing), because the
# router's main default route points into the VPN tunnel.
. "$(dirname "$0")/common.sh"

# ------- Settings: set these in settings.env (repo root); defaults below -------
RADIO="${RADIO:-radio0}"          # radio0 is usually 2.4 GHz (best for IoT); check: uci show wireless | grep band
COUNTRY="${COUNTRY:-US}"
GUEST_SSID="${GUEST_SSID:-Guest}";     GUEST_KEY="${GUEST_KEY:-CHANGE-ME-16+chars-random}"
IOT_SSID="${IOT_SSID:-IoT}";         IOT_KEY="${IOT_KEY:-CHANGE-ME-16+chars-random}"
TV_SSID="${TV_SSID:-TV}";           TV_KEY="${TV_KEY:-CHANGE-ME-16+chars-random}"
# WPA3/WPA2 mixed ('sae-mixed') for phones/laptops/TVs; many smart plugs and
# cameras only do WPA2 ('psk2').
GUEST_ENC="${GUEST_ENC:-sae-mixed}";  IOT_ENC="${IOT_ENC:-psk2}";  TV_ENC="${TV_ENC:-sae-mixed}"
# 1 = Main Wi-Fi gets its own subnet (192.168.50.0/24); Ethernet ports stay on 192.168.1.0/24
# and become the only way to manage the router. Run this step from a WIRED computer.
SPLIT_MAIN_WIFI="${SPLIT_MAIN_WIFI:-1}"
WG_PORT="${WG_PORT:-51821}"
# --------------------------------------------

case "$GUEST_KEY$IOT_KEY$TV_KEY" in *CHANGE-ME*) echo "Set GUEST_KEY, IOT_KEY and TV_KEY in settings.env first."; exit 1;; esac

[ "$SPLIT_MAIN_WIFI" = 1 ] && require_wired
need_pkgs pbr

uci set wireless.$RADIO.country="$COUNTRY"
uci -q delete wireless.$RADIO.disabled || true

# Main Wi-Fi: set it from MAIN_SSID/MAIN_KEY if given, and never leave it open.
# (A fresh OpenWrt install ships an "OpenWrt" network with NO password.)
for s in $(uci show wireless | grep "=wifi-iface$" | cut -d= -f1); do
	case "$(uci -q get "$s.network")" in lan|wlan) ;; *) continue;; esac
	dev=$(uci -q get "$s.device" || true)
	if [ -n "${MAIN_SSID:-}" ] && [ -n "${MAIN_KEY:-}" ]; then
		say "Main Wi-Fi on $dev: '$MAIN_SSID'"
		uci set "$s.ssid=$MAIN_SSID"
		uci set "$s.key=$MAIN_KEY"
		uci set "$s.encryption=${MAIN_ENC:-sae-mixed}"
		uci -q delete "$s.disabled" || true
		[ -n "$dev" ] && { uci set "wireless.$dev.country=$COUNTRY"; uci -q delete "wireless.$dev.disabled" || true; }
	elif [ "$(uci -q get "$s.encryption" || echo none)" = none ]; then
		say "Main Wi-Fi '$(uci -q get "$s.ssid" || true)' on $dev has NO password: turning it off. Set MAIN_SSID and MAIN_KEY (./setup.sh) to use it."
		uci set "$s.disabled=1"
	fi
done

# make_net <name> <router-ip> <ssid> <key> <enc> <isolate 0|1> <egress zone: vpn|wan>
make_net() {
	n=$1; ip=$2; ssid=$3; key=$4; enc=$5; iso=$6; out=$7
	say "Network '$n' ($ip/24, Wi-Fi '$ssid', internet via $out)"
	uci set network.br_$n=device
	uci set network.br_$n.name="br-$n"
	uci set network.br_$n.type='bridge'
	uci set network.br_$n.bridge_empty='1'
	uci set network.$n=interface
	uci set network.$n.proto='static'
	uci set network.$n.device="br-$n"
	uci set network.$n.ipaddr="$ip"
	uci set network.$n.netmask='255.255.255.0'

	uci set wireless.wifi_$n=wifi-iface
	uci set wireless.wifi_$n.device="$RADIO"
	uci set wireless.wifi_$n.mode='ap'
	uci set wireless.wifi_$n.network="$n"
	uci set wireless.wifi_$n.ssid="$ssid"
	uci set wireless.wifi_$n.encryption="$enc"
	uci set wireless.wifi_$n.key="$key"
	uci set wireless.wifi_$n.isolate="$iso"
	uci set wireless.wifi_$n.ieee80211w='1'    # management frame protection (optional mode)

	uci set dhcp.$n=dhcp
	uci set dhcp.$n.interface="$n"
	uci set dhcp.$n.start='100'
	uci set dhcp.$n.limit='100'
	uci set dhcp.$n.leasetime='12h'
	uci set dhcp.$n.force='1'
	uci set dhcp.$n.dhcpv4='server'

	uci set firewall.z_$n=zone
	uci set firewall.z_$n.name="$n"
	uci set firewall.z_$n.network="$n"
	uci set firewall.z_$n.input='REJECT'
	uci set firewall.z_$n.output='ACCEPT'
	uci set firewall.z_$n.forward='REJECT'
	uci set firewall.f_$n=forwarding
	uci set firewall.f_$n.src="$n"
	uci set firewall.f_$n.dest="$out"
	# only DHCP + DNS to the router itself
	uci set firewall.r_$n=rule
	uci set firewall.r_$n.name="$n-DHCP-DNS"
	uci set firewall.r_$n.src="$n"
	uci set firewall.r_$n.dest_port='53 67'
	uci set firewall.r_$n.target='ACCEPT'
}

make_net guest 192.168.10.1 "$GUEST_SSID" "$GUEST_KEY" "$GUEST_ENC" 1 vpn
make_net iot   192.168.20.1 "$IOT_SSID"   "$IOT_KEY"   "$IOT_ENC"   1 wan
make_net tv    192.168.30.1 "$TV_SSID"    "$TV_KEY"    "$TV_ENC"    0 wan

if [ "$SPLIT_MAIN_WIFI" = 1 ]; then
	say "Main Wi-Fi -> own network 'wlan' (192.168.50.0/24, internet via vpn, no router admin)"
	uci set network.br_wlan=device
	uci set network.br_wlan.name='br-wlan'
	uci set network.br_wlan.type='bridge'
	uci set network.br_wlan.bridge_empty='1'
	uci set network.wlan=interface
	uci set network.wlan.proto='static'
	uci set network.wlan.device='br-wlan'
	uci set network.wlan.ipaddr='192.168.50.1'
	uci set network.wlan.netmask='255.255.255.0'
	for s in $(uci show wireless | grep "=wifi-iface$" | cut -d= -f1); do
		[ "$(uci -q get "$s.network")" = lan ] && uci set "$s.network=wlan"
	done
	uci set dhcp.wlan=dhcp
	uci set dhcp.wlan.interface='wlan'
	uci set dhcp.wlan.start='100'
	uci set dhcp.wlan.limit='150'
	uci set dhcp.wlan.leasetime='12h'
	uci set dhcp.wlan.force='1'
	uci set dhcp.wlan.dhcpv4='server'    # required on current OpenWrt, or dnsmasq serves no range
	uci set firewall.z_wlan=zone
	uci set firewall.z_wlan.name='wlan'
	uci set firewall.z_wlan.network='wlan'
	uci set firewall.z_wlan.input='REJECT'
	uci set firewall.z_wlan.output='ACCEPT'
	uci set firewall.z_wlan.forward='ACCEPT'  # Wi-Fi devices may still see each other (AirPlay etc.)
	uci set firewall.f_wlan=forwarding
	uci set firewall.f_wlan.src='wlan'
	uci set firewall.f_wlan.dest='vpn'
	uci set firewall.r_wlan=rule
	uci set firewall.r_wlan.name='wlan-DHCP-DNS-WG'
	uci set firewall.r_wlan.src='wlan'
	uci set firewall.r_wlan.proto='tcp udp'
	uci set firewall.r_wlan.dest_port="53 67 $WG_PORT"
	uci set firewall.r_wlan.target='ACCEPT'
fi

say "pbr: send IoT and TV out the WAN instead of the VPN"
uci set pbr.config.enabled='1'
uci set pbr.config.strict_enforcement='1'
uci set pbr.config.ipv6_enabled='0'
uci -q delete pbr.config.lan_device || true
uci add_list pbr.config.lan_device='br-lan'
uci add_list pbr.config.lan_device='br-iot'
uci add_list pbr.config.lan_device='br-tv'
for s in $(uci show pbr | grep "=policy$" | cut -d= -f1 | sort -r); do
	case "$(uci -q get $s.name)" in TV-no-VPN|IOT-no-VPN) uci delete $s;; esac
done
uci add pbr policy >/dev/null
uci set pbr.@policy[-1].name='TV-no-VPN'
uci set pbr.@policy[-1].src_addr='192.168.30.0/24'
uci set pbr.@policy[-1].interface='wan'
uci add pbr policy >/dev/null
uci set pbr.@policy[-1].name='IOT-no-VPN'
uci set pbr.@policy[-1].src_addr='192.168.20.0/24'
uci set pbr.@policy[-1].interface='wan'

uci commit network; uci commit wireless; uci commit dhcp; uci commit firewall; uci commit pbr

say "Applying"
/etc/init.d/network reload
sleep 5
wifi reload
/etc/init.d/firewall restart >/dev/null 2>&1
/etc/init.d/dnsmasq restart
/etc/init.d/pbr enable
/etc/init.d/pbr restart
/etc/init.d/pbr status 2>&1 | head -3
echo "Done. Connect a device to each Wi-Fi and run the checks in docs/06-verify.md."
