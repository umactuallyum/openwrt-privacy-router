#!/bin/sh
# Builds an iOS/iPadOS configuration profile (.mobileconfig) for the WireGuard app
# that makes the phone tunnel ALWAYS ON and ALL-TRAFFIC:
#   OnDemand=Connect           connects automatically on every network
#   IncludeAllNetworks=true    iOS-level kill switch: nothing leaves outside the tunnel
#   ExcludeLocalNetworks=false public-Wi-Fi LAN traffic also goes into the tunnel
#   ExcludeCellularServices=false  Wi-Fi Calling / MMS / visual voicemail ALSO go through
#                                  the tunnel (iOS excludes them by default)
#   ExcludeAPNs=false          push notifications through the tunnel too
# Creates a NEW peer (fresh keys) and publishes the profile once on the router's web
# server, LAN-only, at a random URL. Download it on the phone over HOME Wi-Fi with the
# tunnel OFF, install it (Settings -> Profile Downloaded), then delete the file.
# Don't edit the tunnel inside the WireGuard app afterwards: that can rewrite the
# profile's settings (observed: Wi-Fi Calling then bypassed the tunnel).
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"
# ------- Settings: set these in settings.env (repo root); defaults below -------
ENDPOINT="${ENDPOINT:-yourname.duckdns.org}"
WG_PORT="${WG_PORT:-51821}"
IOS_PEER_NAME="${IOS_PEER_NAME:-iphone}"
IOS_PEER_IP="${IOS_PEER_IP:-192.168.40.3}"
HOME_SSID="${HOME_SSID:-}"          # optional: tunnel turns OFF on this Wi-Fi (your home network; it's already behind the VPN)
# --------------------------------------------
case "$ENDPOINT" in yourname.*|"") echo "Set DUCK_NAME/ENDPOINT in settings.env first."; exit 1;; esac
umask 077; cd /root/wg-server || exit 1
wg genkey | tee $IOS_PEER_NAME.key | wg pubkey > $IOS_PEER_NAME.pub; wg genpsk > $IOS_PEER_NAME.psk
for s in $(uci show network | grep "=wireguard_vpnserver$" | cut -d= -f1 | sort -r); do [ "$(uci -q get $s.description)" = "$IOS_PEER_NAME" ] && uci delete $s; done
uci add network wireguard_vpnserver >/dev/null
uci set network.@wireguard_vpnserver[-1].description="$IOS_PEER_NAME"
uci set network.@wireguard_vpnserver[-1].public_key="$(cat $IOS_PEER_NAME.pub)"
uci set network.@wireguard_vpnserver[-1].preshared_key="$(cat $IOS_PEER_NAME.psk)"
uci add_list network.@wireguard_vpnserver[-1].allowed_ips="$IOS_PEER_IP/32"
uci commit network; ifup vpnserver
WGCONF="[Interface]
PrivateKey = $(cat $IOS_PEER_NAME.key)
Address = $IOS_PEER_IP/32
DNS = ${IOS_PEER_IP%.*}.1
MTU = 1280

[Peer]
PublicKey = $(cat server.pub)
PresharedKey = $(cat $IOS_PEER_NAME.psk)
Endpoint = $ENDPOINT:$WG_PORT
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25"
RULE_HOME=""
[ -n "$HOME_SSID" ] && RULE_HOME="<dict><key>Action</key><string>Disconnect</string><key>InterfaceTypeMatch</key><string>WiFi</string><key>SSIDMatch</key><array><string>$HOME_SSID</string></array></dict>"
U1=$(tr a-z A-Z < /proc/sys/kernel/random/uuid); U2=$(tr a-z A-Z < /proc/sys/kernel/random/uuid)
TOKEN=$(head -c 12 /dev/urandom | md5sum | cut -c1-20)
OUT=/www/home-vpn-$TOKEN.mobileconfig
cat > $OUT <<EOP
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>PayloadDisplayName</key><string>Home VPN (always on)</string>
  <key>PayloadIdentifier</key><string>home.router.vpn.$U1</string>
  <key>PayloadType</key><string>Configuration</string>
  <key>PayloadUUID</key><string>$U1</string>
  <key>PayloadVersion</key><integer>1</integer>
  <key>PayloadContent</key><array><dict>
    <key>PayloadDisplayName</key><string>Home VPN</string>
    <key>PayloadIdentifier</key><string>home.router.vpn.$U1.wg</string>
    <key>PayloadType</key><string>com.apple.vpn.managed</string>
    <key>PayloadUUID</key><string>$U2</string>
    <key>PayloadVersion</key><integer>1</integer>
    <key>UserDefinedName</key><string>Home VPN</string>
    <key>VPNType</key><string>VPN</string>
    <key>VPNSubType</key><string>com.wireguard.ios</string>
    <key>VendorConfig</key><dict><key>WgQuickConfig</key><string>$WGCONF</string></dict>
    <key>VPN</key><dict>
      <key>RemoteAddress</key><string>$ENDPOINT:$WG_PORT</string>
      <key>AuthenticationMethod</key><string>Password</string>
      <key>OnDemandEnabled</key><integer>1</integer>
      <key>OnDemandRules</key><array>$RULE_HOME<dict><key>Action</key><string>Connect</string></dict></array>
      <key>IncludeAllNetworks</key><true/>
      <key>ExcludeLocalNetworks</key><false/>
      <key>ExcludeCellularServices</key><false/>
      <key>ExcludeAPNs</key><false/>
      <key>EnforceRoutes</key><true/>
    </dict>
  </dict></array>
</dict></plist>
EOP
chmod 644 $OUT; rm -f $IOS_PEER_NAME.key
echo "On the phone (home Wi-Fi, WireGuard tunnel OFF), open in Safari:"
echo "  https://192.168.1.1/home-vpn-$TOKEN.mobileconfig"
echo "Install it, then on the router:  rm $OUT"
