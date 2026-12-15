#!/bin/sh
# Hardening. ADD YOUR SSH KEY FIRST (LuCI -> System -> Administration -> SSH-Keys),
# or you will be locked out of SSH (LuCI keeps working with the password).
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"
[ -s /etc/dropbear/authorized_keys ] || { echo "No SSH key in /etc/dropbear/authorized_keys - add one first."; exit 1; }

say "SSH: keys only, LAN only"
uci set dropbear.@dropbear[0].PasswordAuth='off'
uci set dropbear.@dropbear[0].RootPasswordAuth='off'
uci set dropbear.@dropbear[0].Interface='lan'
uci commit dropbear

say "Wi-Fi: management frame protection on every AP"
for s in $(uci show wireless | grep "=wifi-iface$" | cut -d= -f1); do
	case "$(uci -q get $s.encryption)" in
		sae) uci set $s.ieee80211w='2';;              # WPA3-only: required
		sae-mixed|psk2*) uci set $s.ieee80211w='1';;  # optional (WPA2 clients need it)
	esac
	echo "$(uci -q get $s.ssid): $(uci -q get $s.encryption) pmf=$(uci -q get $s.ieee80211w)"
done
# remove unused open (encryption=none) Wi-Fi configs so they can't be re-enabled by accident
for s in $(uci show wireless | grep "=wifi-iface$" | cut -d= -f1); do
	if [ "$(uci -q get "$s.encryption")" = none ] && [ "$(uci -q get "$s.disabled")" = 1 ]; then
		echo "removing disabled open SSID '$(uci -q get "$s.ssid")'"; uci delete "$s"
	fi
done
uci commit wireless
wifi reload

say "Web UI: HTTPS redirect, LAN-only"
uci set uhttpd.main.redirect_https='1'
uci set uhttpd.main.rfc1918_filter='1'
uci commit uhttpd
/etc/init.d/uhttpd restart

say "Disable UPnP if present (no automatic port openings)"
[ -x /etc/init.d/miniupnpd ] && { /etc/init.d/miniupnpd stop; /etc/init.d/miniupnpd disable; } || echo "UPnP not installed - good."

say "Don't announce the router OS to the ISP (no DHCP hostname)"
uci set network.wan.hostname='*'; uci commit network

say "Restart SSH (this session may drop; reconnect with your key)"
( sleep 2; /etc/init.d/dropbear restart ) >/dev/null 2>&1 </dev/null &
echo "The WAN hostname change applies on the next WAN reconnect (or now: ifup wan)."
echo "Also do by hand:"
echo " - Wi-Fi passwords of 16+ random characters, especially on IoT/TV (they use your real IP)"
echo " - Delete old backups that hold secrets: ls /root"
echo " - Prefer a stable OpenWrt release over SNAPSHOT builds (security fixes)"
