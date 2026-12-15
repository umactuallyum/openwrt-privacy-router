#!/bin/sh
# Keep yourname.duckdns.org pointed at your HOME IP so the phone can always find it.
# IMPORTANT: the IP must be read from the WAN interface. The default "ask a website"
# method would register the commercial VPN's IP, because the router's traffic uses the VPN.
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"
# ------- Settings: set these in settings.env (repo root); defaults below -------
DUCK_NAME="${DUCK_NAME:-yourname}"                 # without .duckdns.org
DUCK_TOKEN="${DUCK_TOKEN:-PASTE-TOKEN-FROM-duckdns.org}"
# --------------------------------------------
case "$DUCK_TOKEN" in PASTE*) echo "Set DUCK_NAME and DUCK_TOKEN first."; exit 1;; esac
need_pkgs ddns-scripts luci-app-ddns ca-bundle
uci -q delete ddns.myddns_ipv4 || true      # remove the example entries
uci -q delete ddns.myddns_ipv6 || true
uci set ddns.duckdns=service
uci set ddns.duckdns.enabled='1'
uci set ddns.duckdns.service_name='duckdns.org'
uci set ddns.duckdns.lookup_host="$DUCK_NAME.duckdns.org"
uci set ddns.duckdns.domain="$DUCK_NAME"
uci set ddns.duckdns.username="$DUCK_NAME"
uci set ddns.duckdns.password="$DUCK_TOKEN"
uci set ddns.duckdns.use_ipv6='0'
uci set ddns.duckdns.interface='wan'
uci set ddns.duckdns.ip_source='network'     # <- the important part
uci set ddns.duckdns.ip_network='wan'
uci set ddns.duckdns.use_https='1'
uci set ddns.duckdns.cacert='/etc/ssl/certs/ca-certificates.crt'
uci set ddns.duckdns.check_interval='10'
uci set ddns.duckdns.check_unit='minutes'
uci set ddns.duckdns.force_interval='24'
uci set ddns.duckdns.force_unit='hours'
uci commit ddns
/etc/init.d/ddns enable
/etc/init.d/ddns restart
sleep 15
grep -E "Update successful|ERROR|WARN" /var/log/ddns/duckdns.log | sed 's/token=[^&]*/token=***/' | tail -3
echo "WAN IP:  $(ubus call network.interface.wan status | jsonfilter -e '@["ipv4-address"][0].address')"
echo "DuckDNS: $(nslookup $DUCK_NAME.duckdns.org 1.1.1.1 2>/dev/null | awk '/^Address/ && !/#/ {print $2}' | tail -1)  (may take a few minutes to match)"
