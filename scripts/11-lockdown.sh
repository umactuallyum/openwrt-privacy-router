#!/bin/sh
# Ingress/egress lockdown. Run LAST, from the wired admin computer.
#  INGRESS  - stock IPv6/IPsec/ping WAN openings disabled (WAN IPv6 is off anyway)
#           - wired LAN: router admin (SSH/HTTP/HTTPS) only from ONE admin workstation (IP + MAC);
#             other wired devices get DHCP, DNS and ping only
#  EGRESS   - the router itself may send to the WAN only: the VPN handshake, phone-tunnel
#             replies, ISP DHCP. Everything else it sends goes through the tunnel or nowhere.
#           - legacy/lateral-movement protocols (telnet, SMTP, SMB, NetBIOS, RPC, TFTP, SNMP,
#             SSDP, memcached) never leave any network
#           - banIP: outbound + inbound blocking of known C2 / hijacked / compromised IPs,
#             on BOTH the WAN and the VPN tunnel (so VPN-routed traffic is covered too)
#  RESILIENCE - DNS/Wi-Fi/SSH daemons are shielded from the OOM killer (128 MB routers)
# Auto-rollback: if you don't confirm within 5 minutes, firewall + DHCP changes are undone.
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"

# ------- Settings (settings.env); defaults below -------
VPN_IF="${VPN_IF:-nordvpn}"
WG_PORT="${WG_PORT:-51821}"
ADMIN_IP="${ADMIN_IP:-}"     # empty = this SSH session's computer
ADMIN_MAC="${ADMIN_MAC:-}"   # empty = looked up from ADMIN_IP
# Keyless, low-RAM feeds. 'threatview' (~14k IPs) can OOM a 128 MB router while loading.
BANIP_FEEDS="${BANIP_FEEDS:-feodo spamhaus etcompromised}"
LEGACY_TCP="${LEGACY_TCP:-23 25 135 137:139 445 593 2323 11211}"
LEGACY_UDP="${LEGACY_UDP:-69 137:138 161:162 1900 11211}"
# -------------------------------------------------------

require_wired
[ -n "$ADMIN_IP" ] || ADMIN_IP=$(echo "${SSH_CLIENT:-}" | cut -d' ' -f1)
[ -n "$ADMIN_MAC" ] || ADMIN_MAC=$(ip neigh show "$ADMIN_IP" 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="lladdr") print $(i+1)}')
case "$ADMIN_IP" in 192.168.1.*) ;; *) echo "Admin IP '$ADMIN_IP' is not on the wired LAN (192.168.1.x). Set ADMIN_IP/ADMIN_MAC."; exit 1;; esac
[ -n "$ADMIN_MAC" ] || { echo "Can't find the admin MAC for $ADMIN_IP. Set ADMIN_MAC."; exit 1; }
VPN_EP=$(uci -q get network.@wireguard_${VPN_IF}[0].endpoint_host)
VPN_EP_PORT=$(uci -q get network.@wireguard_${VPN_IF}[0].endpoint_port)
echo "$VPN_EP" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || { echo "VPN endpoint must be an IP (got '$VPN_EP'). Run step 01 first."; exit 1; }
echo "Admin workstation: $ADMIN_IP ($ADMIN_MAC)   VPN endpoint: $VPN_EP:$VPN_EP_PORT"

say "Rollback armed (5 min)"
mkdir -p /tmp/lockdown-bak && cp /etc/config/firewall /etc/config/dhcp /tmp/lockdown-bak/
rm -f /tmp/lockdown-ok
( trap '' HUP; sleep 300; [ -f /tmp/lockdown-ok ] || { cp /tmp/lockdown-bak/* /etc/config/; fw4 reload; /etc/init.d/dnsmasq restart; logger -t lockdown "rolled back"; } ) </dev/null >/dev/null 2>&1 &

rule_by_name() { for s in $(uci show firewall | grep "=rule$" | cut -d= -f1); do [ "$(uci -q get "$s.name")" = "$1" ] && echo "$s"; done; true; }
for x in o_wan_vpn o_wan_wgs o_wan_dhcp r_lan_svc r_lan_icmp r_lan_admin b_legacy_tcp b_legacy_udp; do uci -q delete firewall.$x || true; done

say "Ingress: disable unused stock WAN openings"
for n in Allow-DHCPv6 Allow-MLD Allow-ICMPv6-Input Allow-ICMPv6-Forward Allow-IPSec-ESP Allow-ISAKMP Allow-Ping Allow-IGMP; do
	s=$(rule_by_name "$n"); if [ -n "$s" ]; then uci set "$s.enabled=0"; fi
done

say "Ingress: router admin only from the admin workstation"
uci set dhcp.admin_pc=host
uci set dhcp.admin_pc.name='admin-pc'
uci set dhcp.admin_pc.mac="$ADMIN_MAC"
uci set dhcp.admin_pc.ip="$ADMIN_IP"
uci set "$(zone_sec lan).input=REJECT"
uci set firewall.r_lan_svc=rule
uci set firewall.r_lan_svc.name='lan-DHCP-DNS'
uci set firewall.r_lan_svc.src='lan'
uci set firewall.r_lan_svc.proto='tcp udp'
uci set firewall.r_lan_svc.dest_port='53 67'
uci set firewall.r_lan_svc.target='ACCEPT'
uci set firewall.r_lan_icmp=rule
uci set firewall.r_lan_icmp.name='lan-Ping'
uci set firewall.r_lan_icmp.src='lan'
uci set firewall.r_lan_icmp.proto='icmp'
uci set firewall.r_lan_icmp.icmp_type='echo-request'
uci set firewall.r_lan_icmp.target='ACCEPT'
uci set firewall.r_lan_admin=rule
uci set firewall.r_lan_admin.name='lan-Admin-workstation-only'
uci set firewall.r_lan_admin.src='lan'
uci set firewall.r_lan_admin.src_ip="$ADMIN_IP"
uci set firewall.r_lan_admin.src_mac="$ADMIN_MAC"
uci set firewall.r_lan_admin.proto='tcp'
uci set firewall.r_lan_admin.dest_port='22 80 443'
uci set firewall.r_lan_admin.target='ACCEPT'

say "Egress: router -> WAN limited to VPN handshake, phone-tunnel replies, DHCP"
uci set "$(zone_sec wan).output=REJECT"
uci set firewall.o_wan_vpn=rule
uci set firewall.o_wan_vpn.name='Out-WAN-VPN-endpoint-only'
uci set firewall.o_wan_vpn.dest='wan'
uci set firewall.o_wan_vpn.proto='udp'
uci set firewall.o_wan_vpn.dest_ip="$VPN_EP"
uci set firewall.o_wan_vpn.dest_port="$VPN_EP_PORT"
uci set firewall.o_wan_vpn.target='ACCEPT'
uci set firewall.o_wan_wgs=rule
uci set firewall.o_wan_wgs.name='Out-WAN-WG-server-replies'
uci set firewall.o_wan_wgs.dest='wan'
uci set firewall.o_wan_wgs.proto='udp'
uci set firewall.o_wan_wgs.src_port="$WG_PORT"
uci set firewall.o_wan_wgs.target='ACCEPT'
uci set firewall.o_wan_dhcp=rule
uci set firewall.o_wan_dhcp.name='Out-WAN-DHCP'
uci set firewall.o_wan_dhcp.dest='wan'
uci set firewall.o_wan_dhcp.proto='udp'
uci set firewall.o_wan_dhcp.src_port='68'
uci set firewall.o_wan_dhcp.dest_port='67'
uci set firewall.o_wan_dhcp.target='ACCEPT'

say "Egress: legacy protocols never leave any network"
uci set firewall.b_legacy_tcp=rule
uci set firewall.b_legacy_tcp.name='Block-Egress-legacy-TCP'
uci set firewall.b_legacy_tcp.src='*'
uci set firewall.b_legacy_tcp.dest='*'
uci set firewall.b_legacy_tcp.proto='tcp'
uci set firewall.b_legacy_tcp.dest_port="$LEGACY_TCP"
uci set firewall.b_legacy_tcp.target='REJECT'
uci set firewall.b_legacy_udp=rule
uci set firewall.b_legacy_udp.name='Block-Egress-legacy-UDP'
uci set firewall.b_legacy_udp.src='*'
uci set firewall.b_legacy_udp.dest='*'
uci set firewall.b_legacy_udp.proto='udp'
uci set firewall.b_legacy_udp.dest_port="$LEGACY_UDP"
uci set firewall.b_legacy_udp.target='REJECT'

uci commit dhcp; uci commit firewall
if ! fw4 check >/dev/null 2>&1; then cp /tmp/lockdown-bak/* /etc/config/; echo "fw4 check failed - restored, nothing changed."; exit 1; fi
fw4 reload 2>&1 | grep -v '^\[!\]' || true
/etc/init.d/dnsmasq reload

say "OOM shield for DNS / Wi-Fi / SSH daemons"
cp "$HERE/../files/usr/sbin/oom-protect" /usr/sbin/oom-protect; chmod +x /usr/sbin/oom-protect
/usr/sbin/oom-protect
grep -q oom-protect /etc/crontabs/root 2>/dev/null || echo "*/2 * * * * /usr/sbin/oom-protect" >> /etc/crontabs/root
grep -qx /usr/sbin/oom-protect /etc/sysupgrade.conf || echo /usr/sbin/oom-protect >> /etc/sysupgrade.conf

say "banIP: threat-intel blocking on WAN + VPN tunnel ($BANIP_FEEDS)"
need_pkgs banip
uci set banip.global.ban_enabled=1
uci set banip.global.ban_autodetect=0
uci -q delete banip.global.ban_ifv4 || true; uci add_list banip.global.ban_ifv4=wan; uci add_list banip.global.ban_ifv4="$VPN_IF"
uci -q delete banip.global.ban_dev || true;  uci add_list banip.global.ban_dev=wan;  uci add_list banip.global.ban_dev="$VPN_IF"
uci set banip.global.ban_protov4=1; uci set banip.global.ban_protov6=0
uci -q delete banip.global.ban_feed || true
for f in $BANIP_FEEDS; do uci add_list banip.global.ban_feed="$f"; done
uci set banip.global.ban_loglimit=0          # no log monitor: nothing can reach SSH/LuCI from outside
uci set banip.global.ban_logoutbound=1       # log outbound hits -> sec-monitor "THREAT BLOCKED"
uci set banip.global.ban_cores=1
uci set banip.global.ban_splitsize=256       # small nft batches: lower peak RAM while loading
uci set banip.global.ban_triggerdelay=180    # at boot, let the DNS blocklist load first
uci set banip.global.ban_fetchcmd=uclient-fetch
uci commit banip
for a in 192.168.0.0/16 "$(uci -q get network.$VPN_IF.addresses | cut -d' ' -f1)" "$VPN_EP" $(uci -q get dhcp.@dnsmasq[0].server); do
	if [ -n "$a" ] && ! grep -qxF "$a" /etc/banip/banip.allowlist; then echo "$a" >> /etc/banip/banip.allowlist; fi
done
grep -qx /etc/banip/banip.allowlist /etc/sysupgrade.conf || echo /etc/banip/banip.allowlist >> /etc/sysupgrade.conf
grep -q "banip reload" /etc/crontabs/root || echo "30 4 * * 0 /etc/init.d/banip reload >/dev/null 2>&1" >> /etc/crontabs/root
/etc/init.d/cron restart
/etc/init.d/banip enable
/etc/init.d/banip restart >/dev/null 2>&1 || true
/etc/init.d/banip status 2>&1 | grep -E "status|element_count|active_devices" || true

say "Monitoring: outbound threat blocks -> /root/security.log"
cp "$HERE/../files/usr/sbin/sec-monitor" /usr/sbin/sec-monitor; chmod +x /usr/sbin/sec-monitor

echo
echo "Now test from the admin computer: new SSH session, https://192.168.1.1, a website."
echo "If all work, confirm within 5 minutes:   ssh root@192.168.1.1 touch /tmp/lockdown-ok"
echo "(Otherwise the firewall/DHCP changes roll back automatically.)"
