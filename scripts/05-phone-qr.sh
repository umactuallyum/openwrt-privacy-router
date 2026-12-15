#!/bin/sh
# Print the phone's WireGuard config as a QR code. Run it in your own SSH session:
# the QR contains the phone's PRIVATE key, so don't paste it into chats/tickets.
# Then: WireGuard app -> + -> Scan from QR code.
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/common.sh"
# ------- Settings: set these in settings.env (repo root); defaults below -------
ENDPOINT="${ENDPOINT:-yourname.duckdns.org}"   # or your WAN IP for a first test
WG_PORT="${WG_PORT:-51821}"
WG_NET="${WG_NET:-192.168.40}"
PEER_NAME="${PEER_NAME:-phone}"
FULL_TUNNEL="${FULL_TUNNEL:-1}"   # 1 = all phone traffic via home (+VPN, ad blocking); 0 = only home LAN
# --------------------------------------------
case "$ENDPOINT" in yourname.*|"") echo "Set DUCK_NAME/ENDPOINT in settings.env first."; exit 1;; esac
cd /root/wg-server || exit 1
[ -f $PEER_NAME.key ] || { echo "No $PEER_NAME.key (already deleted?). Re-run 04-wg-server.sh to make a new one."; exit 1; }
if [ "$FULL_TUNNEL" = 1 ]; then ALLOWED="0.0.0.0/0"; else ALLOWED="192.168.1.0/24, $WG_NET.0/24"; fi
umask 077
cat > /tmp/$PEER_NAME.conf <<EOC
[Interface]
PrivateKey = $(cat $PEER_NAME.key)
Address = $WG_NET.2/32
DNS = $WG_NET.1
MTU = 1280

[Peer]
PublicKey = $(cat server.pub)
PresharedKey = $(cat $PEER_NAME.psk)
Endpoint = $ENDPOINT:$WG_PORT
AllowedIPs = $ALLOWED
PersistentKeepalive = 25
EOC
qrencode -t ansiutf8 < /tmp/$PEER_NAME.conf
rm -f /tmp/$PEER_NAME.conf
echo
echo "After the phone has connected once (wg show vpnserver shows a handshake),"
echo "delete the router's copy of the phone's private key:"
echo "  rm /root/wg-server/$PEER_NAME.key"
