#!/bin/sh
# WireGuard server so your phone can join the home network from anywhere.
# Phone internet then leaves home through the VPN, with the same kill switch.
#
# THE TRAP (why most guides fail on a VPN router): the router's own default route
# points into the commercial VPN. Replies from the WireGuard server would leave via
# the VPN with the VPN's source IP, the phone ignores them, and the handshake
# never completes (works on home Wi-Fi, fails on cellular). The fix is an ip rule
# that sends packets with UDP *source* port $WG_PORT out the real WAN. It sits at
# priority 100, outside pbr's range, so pbr restarts can't delete it, and it
# re-applies on every WAN ifup and every 2 minutes from cron. A second rule
# (priority 99) keeps replies to LAN clients on the LAN, so the same phone
# profile also works at home on Wi-Fi (needed for an always-on tunnel).
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"

# ------- Settings: set these in settings.env (repo root); defaults below -------
WG_PORT="${WG_PORT:-51821}"                 # 51820 is often used by the VPN client already
WG_NET="${WG_NET:-192.168.40}"             # server = .1, phone = .2
PEER_NAME="${PEER_NAME:-phone}"
ISOLATE="${ISOLATE:-1}"          # 1 = phone gets internet via VPN + DNS only (like Guest); 0 = also router admin + Main LAN
WG_ALT_PORT="${WG_ALT_PORT-443}" # extra UDP port forwarded to WG_PORT for networks that block odd ports (set "" to disable)
WG_MTU="${WG_MTU:-1280}"         # safe for cellular / IPv6-only carriers
# --------------------------------------------

say "Packages"
need_pkgs wireguard-tools qrencode conntrack

say "CGNAT check"
WANIP=$(ubus call network.interface.wan status | jsonfilter -e '@["ipv4-address"][0].address')
echo "WAN address: $WANIP"
case "$WANIP" in
	10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*)
		echo "!! Your WAN address is private/CGNAT. Nothing on the internet can reach it."
		echo "!! Ask your ISP for a public IPv4, or use Tailscale/ZeroTier instead."; exit 1;;
esac

say "Keys (stored in /root/wg-server, root-only)"
umask 077; mkdir -p /root/wg-server; cd /root/wg-server || exit 1
[ -f server.key ] || wg genkey | tee server.key | wg pubkey > server.pub
[ -f $PEER_NAME.key ] || { wg genkey | tee $PEER_NAME.key | wg pubkey > $PEER_NAME.pub; wg genpsk > $PEER_NAME.psk; }

say "Interface 'vpnserver' $WG_NET.1/24 on UDP $WG_PORT"
uci set network.vpnserver=interface
uci set network.vpnserver.proto='wireguard'
uci set network.vpnserver.private_key="$(cat server.key)"
uci set network.vpnserver.listen_port="$WG_PORT"
uci set network.vpnserver.mtu="$WG_MTU"
uci -q delete network.vpnserver.addresses || true
uci add_list network.vpnserver.addresses="$WG_NET.1/24"
uci set network.vpnserver.mtu='1280'   # fits inside the NordVPN tunnel (MTU 1380) and small-MTU networks; keeps Wi-Fi Calling IKE/IPsec packets unfragmented
for s in $(uci show network | grep "=wireguard_vpnserver$" | cut -d= -f1 | sort -r); do
	[ "$(uci -q get $s.description)" = "$PEER_NAME" ] && uci delete $s
done
uci add network wireguard_vpnserver >/dev/null
uci set network.@wireguard_vpnserver[-1].description="$PEER_NAME"
uci set network.@wireguard_vpnserver[-1].public_key="$(cat $PEER_NAME.pub)"
uci set network.@wireguard_vpnserver[-1].preshared_key="$(cat $PEER_NAME.psk)"
uci add_list network.@wireguard_vpnserver[-1].allowed_ips="$WG_NET.2/32"
uci commit network

say "Firewall zone 'remote' (internet only via VPN)"
uci set firewall.z_remote=zone
uci set firewall.z_remote.name='remote'
uci set firewall.z_remote.network='vpnserver'
[ "$ISOLATE" = 1 ] && uci set firewall.z_remote.input='REJECT' || uci set firewall.z_remote.input='ACCEPT'
uci set firewall.z_remote.output='ACCEPT'
uci set firewall.z_remote.forward='REJECT'
[ "$ISOLATE" = 1 ] && del_fwd remote lan || add_fwd remote lan
uci set firewall.r_remote_dns=rule
uci set firewall.r_remote_dns.name='remote-DNS'
uci set firewall.r_remote_dns.src='remote'
uci set firewall.r_remote_dns.dest_port='53'
uci set firewall.r_remote_dns.proto='tcp udp'
uci set firewall.r_remote_dns.target='ACCEPT'
add_fwd remote vpn
uci set firewall.r_wg_server=rule
uci set firewall.r_wg_server.name='Allow-WG-Server'
uci set firewall.r_wg_server.src='wan'
uci set firewall.r_wg_server.proto='udp'
uci set firewall.r_wg_server.dest_port="$WG_PORT"
uci set firewall.r_wg_server.target='ACCEPT'
# Also accept the tunnel on UDP 443: many hotel/cafe/work networks block odd UDP ports
# but allow 443 (QUIC). Redirected to $WG_PORT, so the reply-routing rules still match.
uci set firewall.d_wg_443=redirect
uci set firewall.d_wg_443.name='WG-Server-UDP443'
uci set firewall.d_wg_443.src='wan'
uci set firewall.d_wg_443.proto='udp'
uci set firewall.d_wg_443.src_dport='443'
uci set firewall.d_wg_443.dest_port="$WG_PORT"
uci set firewall.d_wg_443.target='DNAT'
uci set firewall.d_wg_443.family='ipv4'
uci -q delete firewall.d_wg_alt || true
if [ -n "$WG_ALT_PORT" ]; then
	# Hotel/airport Wi-Fi often only allows web ports; UDP 443 looks like QUIC (HTTP/3).
	uci set firewall.d_wg_alt=redirect
	uci set firewall.d_wg_alt.name="WG-Server-UDP$WG_ALT_PORT"
	uci set firewall.d_wg_alt.src='wan'
	uci set firewall.d_wg_alt.proto='udp'
	uci set firewall.d_wg_alt.src_dport="$WG_ALT_PORT"
	uci set firewall.d_wg_alt.dest_port="$WG_PORT"
	uci set firewall.d_wg_alt.target='DNAT'
	uci set firewall.d_wg_alt.family='ipv4'
fi
uci set firewall.d_remote=redirect
uci set firewall.d_remote.name='remote-Force-DNS'
uci set firewall.d_remote.src='remote'
uci set firewall.d_remote.src_dport='53'
uci set firewall.d_remote.proto='tcp udp'
uci set firewall.d_remote.target='DNAT'
uci set firewall.b_dot_remote=rule
uci set firewall.b_dot_remote.name='Block-DoT-remote'
uci set firewall.b_dot_remote.src='remote'
uci set firewall.b_dot_remote.dest='*'
uci set firewall.b_dot_remote.proto='tcp udp'
uci set firewall.b_dot_remote.dest_port='853'
uci set firewall.b_dot_remote.target='REJECT'
uci commit firewall

say "pbr must ignore the server interface"
uci -q del_list pbr.config.ignored_interface='vpnserver' || true
uci add_list pbr.config.ignored_interface='vpnserver'
uci commit pbr

say "Reply routing fix (the trap)"
HP=/etc/hotplug.d/iface/99-wgserver-wan
sed "s/51821/$WG_PORT/g" "$HERE/../files/etc/hotplug.d/iface/99-wgserver-wan" > $HP
chmod +x $HP
grep -q 99-wgserver-wan /etc/crontabs/root || echo "*/2 * * * * /bin/sh $HP" >> /etc/crontabs/root
grep -q 99-wgserver-wan /etc/sysupgrade.conf || echo $HP >> /etc/sysupgrade.conf
/etc/init.d/cron restart

say "Applying"
ifup vpnserver
/etc/init.d/firewall restart >/dev/null 2>&1
/etc/init.d/pbr restart >/dev/null 2>&1
sh $HP
conntrack -D -p udp --orig-port-dst "$WG_PORT" >/dev/null 2>&1 || true
ip rule | grep "sport $WG_PORT" && echo "Reply rule OK"
wg show vpnserver | head -4
echo
echo "Next: run 06-ddns-duckdns.sh (recommended), then 05-phone-qr.sh from YOUR OWN terminal."
