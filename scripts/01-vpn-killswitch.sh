#!/bin/sh
# Whole-home WireGuard VPN client with a firewall kill switch.
#
# How the kill switch works: the trusted zones (lan, and later guest/remote) are only
# allowed to FORWARD to the "vpn" zone. There is no lan->wan forwarding at all, so if
# the tunnel goes down their packets have nowhere to go and are rejected. No leak.
# IPv6 is disabled on WAN/LAN so nothing can route around the IPv4-only tunnel.
#
# Get NordVPN WireGuard ("NordLynx") values:
#   1. Create an access token: NordVPN account -> Services -> NordVPN -> Manual setup.
#   2. Your private key:
#        curl -s -u token:<TOKEN> https://api.nordvpn.com/v1/users/services/credentials
#      -> "nordlynx_private_key"
#   3. A server (IP + public key):
#        curl -s "https://api.nordvpn.com/v1/servers/recommendations?filters\[servers_technologies\]\[identifier\]=wireguard_udp&limit=1"
#      -> "station" = endpoint IP, technologies[].metadata[].value = server public key
#   Interface address for NordLynx is 10.5.0.2. Other providers give you a .conf file:
#   copy PrivateKey/Address/PublicKey/Endpoint/DNS from it.
. "$(dirname "$0")/common.sh"

# ------- Settings: set these in settings.env (repo root); defaults below -------
VPN_IF="${VPN_IF:-nordvpn}"                       # interface name (keep short, no dashes)
VPN_PRIVATE_KEY="${VPN_PRIVATE_KEY:-PASTE_PRIVATE_KEY}"
VPN_ADDRESS="${VPN_ADDRESS:-10.5.0.2/16}"
VPN_PEER_PUBKEY="${VPN_PEER_PUBKEY:-PASTE_SERVER_PUBLIC_KEY}"
VPN_ENDPOINT="${VPN_ENDPOINT:-SERVER_IP}"               # use an IP, not a hostname (DNS isn't up before the tunnel)
VPN_PORT="${VPN_PORT:-51820}"
VPN_DNS1="${VPN_DNS1:-103.86.96.100}"               # NordVPN DNS; reached through the tunnel
VPN_DNS2="${VPN_DNS2:-103.86.99.100}"
VPN_MTU="${VPN_MTU:-1380}"
# --------------------------------------------

case "$VPN_PRIVATE_KEY$VPN_PEER_PUBKEY$VPN_ENDPOINT" in *PASTE*|*SERVER_IP*) echo "Set the VPN values in settings.env first."; exit 1;; esac

say "Packages"
need_pkgs wireguard-tools kmod-wireguard luci-proto-wireguard

say "WireGuard client interface '$VPN_IF'"
uci -q delete network.$VPN_IF || true
for s in $(uci show network | grep "=wireguard_$VPN_IF$" | cut -d= -f1); do uci delete "$s"; done
uci set network.$VPN_IF=interface
uci set network.$VPN_IF.proto='wireguard'
uci set network.$VPN_IF.private_key="$VPN_PRIVATE_KEY"
uci add_list network.$VPN_IF.addresses="$VPN_ADDRESS"
uci set network.$VPN_IF.mtu="$VPN_MTU"
uci set network.$VPN_IF.auto='1'
uci add network wireguard_$VPN_IF >/dev/null
uci set network.@wireguard_${VPN_IF}[-1].description='vpn-provider'
uci set network.@wireguard_${VPN_IF}[-1].public_key="$VPN_PEER_PUBKEY"
uci set network.@wireguard_${VPN_IF}[-1].endpoint_host="$VPN_ENDPOINT"
uci set network.@wireguard_${VPN_IF}[-1].endpoint_port="$VPN_PORT"
uci add_list network.@wireguard_${VPN_IF}[-1].allowed_ips='0.0.0.0/0'
uci set network.@wireguard_${VPN_IF}[-1].route_allowed_ips='1'   # default route via tunnel
uci set network.@wireguard_${VPN_IF}[-1].persistent_keepalive='25'

say "No ISP DNS, no IPv6 (prevents DNS and IPv6 leaks)"
uci set network.wan.peerdns='0'
uci set network.wan.ipv6='0'
uci set network.lan.ipv6='0'
uci -q get network.wan6 >/dev/null && uci set network.wan6.disabled='1'
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.dhcpv6='disabled'
uci commit network

say "dnsmasq upstream = VPN DNS only"
uci set dhcp.@dnsmasq[0].noresolv='1'
uci -q delete dhcp.@dnsmasq[0].server || true
uci add_list dhcp.@dnsmasq[0].server="$VPN_DNS1"
uci add_list dhcp.@dnsmasq[0].server="$VPN_DNS2"
uci -q del_list dhcp.@dnsmasq[0].notinterface='wan' || true
uci -q del_list dhcp.@dnsmasq[0].notinterface="$VPN_IF" || true
uci add_list dhcp.@dnsmasq[0].notinterface='wan'
uci add_list dhcp.@dnsmasq[0].notinterface="$VPN_IF"
uci commit dhcp

say "Firewall: vpn zone + kill switch"
Z=$(zone_sec vpn)
if [ -z "$Z" ]; then uci add firewall zone >/dev/null; Z="firewall.@zone[-1]"; fi
uci set $Z.name='vpn'
uci -q delete $Z.network || true
uci add_list $Z.network="$VPN_IF"
uci set $Z.input='DROP'
uci set $Z.output='ACCEPT'
uci set $Z.forward='REJECT'
uci set $Z.masq='1'
uci set $Z.mtu_fix='1'
del_fwd lan wan      # removing lan -> wan IS the kill switch
add_fwd lan vpn
uci commit firewall

say "Watchdog: restart the tunnel if no handshake for 3 minutes"
cat > /root/vpn-watchdog.sh <<WD
#!/bin/sh
last=\$(wg show $VPN_IF latest-handshakes 2>/dev/null | awk '{print \$2}')
now=\$(date +%s)
if [ -z "\$last" ] || [ \$((now - last)) -gt 180 ]; then
  logger -t vpn-watchdog "Tunnel stale, restarting"
  ifup $VPN_IF
fi
WD
chmod +x /root/vpn-watchdog.sh
grep -q vpn-watchdog /etc/crontabs/root 2>/dev/null || echo "*/2 * * * * /root/vpn-watchdog.sh" >> /etc/crontabs/root
grep -q vpn-watchdog /etc/sysupgrade.conf || echo /root/vpn-watchdog.sh >> /etc/sysupgrade.conf
/etc/init.d/cron enable; /etc/init.d/cron restart

# keep step 11's router-egress rule pointed at the (possibly new) VPN endpoint
if uci -q get firewall.o_wan_vpn >/dev/null; then
	uci set firewall.o_wan_vpn.dest_ip="$VPN_ENDPOINT"; uci set firewall.o_wan_vpn.dest_port="$VPN_PORT"; uci commit firewall
	uci -q get banip.global >/dev/null && { grep -qxF "$VPN_ENDPOINT" /etc/banip/banip.allowlist 2>/dev/null || echo "$VPN_ENDPOINT" >> /etc/banip/banip.allowlist; }
fi

say "Applying (network restarts; you may lose connection for ~20 s)"
/etc/init.d/network reload
sleep 8
/etc/init.d/firewall restart >/dev/null 2>&1
/etc/init.d/dnsmasq restart
sleep 5
wg show $VPN_IF | grep -E "endpoint|latest handshake" || echo "No handshake yet - check keys/endpoint."
echo "Test from a LAN device: https://ifconfig.me should show the VPN's IP."
