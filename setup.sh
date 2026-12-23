#!/bin/sh
# Guided setup: answer a few questions, get a validated settings.env, then deploy.
#   ./setup.sh
# Re-run any time; your previous answers become the defaults.
# Nothing you type here leaves this computer, except what deploy.sh puts on your router
# (and a NordVPN access token, if you choose that option, sent only to api.nordvpn.com).
set -e
cd "$(dirname "$0")"
umask 077

if [ -t 0 ]; then TTY=1; else TTY=0; fi
b() { printf '\033[1m%s\033[0m\n' "$*"; }
h() { printf '\n\033[1;34m== %s ==\033[0m\n' "$*"; }
warn() { printf '\033[33m! %s\033[0m\n' "$*"; }

# ask VAR "question" "default"
ask() {
	eval "cur=\${$1:-$3}"
	printf '%s [%s]: ' "$2" "$cur"
	IFS= read -r ans || ans=""
	[ -n "$ans" ] || ans="$cur"
	eval "$1=\$ans"
}
# yesno VAR "question" y|n   -> VAR=1|0
yesno() {
	eval "cur=\${$1:-}"
	case "$cur" in 1) d=y;; 0) d=n;; *) d=$3;; esac
	printf '%s (y/n) [%s]: ' "$2" "$d"
	IFS= read -r ans || ans=""
	[ -n "$ans" ] || ans=$d
	case "$ans" in [Yy]*) eval "$1=1";; *) eval "$1=0";; esac
}
# hidden input (no echo when interactive)
read_secret() {
	if [ $TTY = 1 ]; then stty -echo; IFS= read -r sec || sec=""; stty echo; echo; else IFS= read -r sec || sec=""; fi
}
genpw() {
	# 20 random chars in 4 groups, easy to type on a TV remote (no ambiguous chars): ~99 bits
	g=$(LC_ALL=C tr -dc 'abcdefghjkmnpqrstuvwxyz23456789' </dev/urandom | head -c 20)
	echo "$g" | sed 's/\(.....\)\(.....\)\(.....\)\(.....\)/\1-\2-\3-\4/'
}
# askpw VAR "network": Enter = keep / generate
GENERATED=""
askpw() {
	eval "cur=\${$1:-}"
	case "$cur" in *CHANGE-ME*) cur="";; esac
	if [ -n "$cur" ]; then printf '%s password (Enter = keep current, "new" = generate): ' "$2"
	else printf '%s password (Enter = generate a strong one): ' "$2"; fi
	read_secret
	case "$sec" in
		"") [ -n "$cur" ] && return 0; sec=$(genpw); GENERATED="$GENERATED\n  $2: $sec";;
		new) sec=$(genpw); GENERATED="$GENERATED\n  $2: $sec";;
	esac
	n=${#sec}
	if [ "$n" -lt 8 ] || [ "$n" -gt 63 ]; then warn "Wi-Fi passwords must be 8-63 characters. Try again."; askpw "$1" "$2"; return; fi
	[ "$n" -lt 16 ] && warn "$2: under 16 characters is crackable offline if someone captures a handshake."
	eval "$1=\$sec"
}
is_ip() { echo "$1" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; }
resolve() {   # hostname -> IPv4 (Linux, macOS, WSL)
	{ getent ahostsv4 "$1" 2>/dev/null || dig +short A "$1" 2>/dev/null || host -t A "$1" 2>/dev/null; } |
		grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1 || true
}
q() { printf '%s' "$1" | sed 's/[\\"$`]/\\&/g'; }   # escape for "..." in settings.env

# ---------------------------------------------------------------------------
b "OpenWrt privacy router - guided setup"
echo "Press Enter to accept the [default]. You can re-run this any time."
if [ -f settings.env ]; then echo "Loading your previous answers from settings.env"; . ./settings.env; fi
for c in ssh ssh-keygen tar; do
	command -v "$c" >/dev/null 2>&1 || { echo "'$c' is missing on this computer. See docs/00-start-here.md (Windows: run this inside WSL Ubuntu)."; exit 1; }
done

h "1/7 Router"
echo "Run this from a computer plugged into the router with an Ethernet cable."
ask ROUTER_IP "Router address" "$(echo "${ROUTER:-root@192.168.1.1}" | sed 's/.*@//')"
ROUTER="root@$ROUTER_IP"
ask COUNTRY "Wi-Fi country code (US, GB, DE, ...)" "US"

h "2/7 SSH key (needed: step 07 turns off password logins)"
KEY=""
for k in "$HOME/.ssh/id_ed25519.pub" "$HOME/.ssh/id_ecdsa.pub" "$HOME/.ssh/id_rsa.pub"; do [ -f "$k" ] && { KEY=$k; break; }; done
if ssh -n -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "$ROUTER" true 2>/dev/null; then
	echo "Key login to $ROUTER already works."
else
	if [ -z "$KEY" ]; then
		yesno MKKEY "No SSH key found. Create one now (~/.ssh/id_ed25519)?" y
		[ "$MKKEY" = 1 ] && { mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"; ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519" -N "" -C privacy-router >/dev/null; KEY="$HOME/.ssh/id_ed25519.pub"; }
	fi
	if [ -n "$KEY" ]; then
		yesno PUTKEY "Install $KEY on the router? (you may be asked for the router password once)" y
		[ "$PUTKEY" = 1 ] && ssh -o StrictHostKeyChecking=accept-new "$ROUTER" "mkdir -p /etc/dropbear && cat >> /etc/dropbear/authorized_keys && chmod 600 /etc/dropbear/authorized_keys" < "$KEY" && echo "Key installed."
	fi
	ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$ROUTER" true 2>/dev/null ||
		warn "Key login to $ROUTER still doesn't work. Check the cable and address; see docs/00-start-here.md."
fi

h "3/7 VPN (all Main/Guest/phone traffic goes through it; no VPN = no internet)"
echo "  1) NordVPN - fetch keys automatically with an access token"
echo "  2) Any provider - import a WireGuard .conf file"
echo "  3) Type the values in"
echo "  4) Keep current values"
d=1; case "${VPN_PRIVATE_KEY:-PASTE}" in PASTE*) ;; *) d=4;; esac
ask VPN_MODE "Choose" "$d"
case "$VPN_MODE" in
1)
	command -v curl >/dev/null || { echo "curl is required for this option."; exit 1; }
	echo "NordVPN dashboard -> Manual setup -> Generate access token. (Used once, not saved.)"
	printf 'Access token: '; read_secret; TOKEN=$sec
	CRED=$(curl -fsS -u "token:$TOKEN" https://api.nordvpn.com/v1/users/services/credentials) || { echo "Token rejected."; exit 1; }
	unset TOKEN
	VPN_PRIVATE_KEY=$(printf '%s' "$CRED" | sed -n 's/.*"nordlynx_private_key" *: *"\([^"]*\)".*/\1/p')
	SRV=$(curl -fsS 'https://api.nordvpn.com/v1/servers/recommendations?filters\[servers_technologies\]\[identifier\]=wireguard_udp&limit=1')
	VPN_ENDPOINT=$(printf '%s' "$SRV" | sed -n 's/.*"station" *: *"\([0-9.]*\)".*/\1/p' | head -1)
	VPN_PEER_PUBKEY=$(printf '%s' "$SRV" | tr '{' '\n' | sed -n 's/.*"name" *: *"public_key" *, *"value" *: *"\([^"]*\)".*/\1/p' | head -1)
	SRV_NAME=$(printf '%s' "$SRV" | sed -n 's/.*"hostname" *: *"\([^"]*\)".*/\1/p' | head -1)
	VPN_ADDRESS="10.5.0.2/16"; VPN_PORT=51820; VPN_DNS1=103.86.96.100; VPN_DNS2=103.86.99.100; VPN_MTU=1380; VPN_IF=nordvpn
	[ -n "$VPN_PRIVATE_KEY" ] && [ -n "$VPN_ENDPOINT" ] && [ -n "$VPN_PEER_PUBKEY" ] || { echo "Couldn't read the NordVPN API response. Use option 2 or 3."; exit 1; }
	echo "Server: ${SRV_NAME:-?} ($VPN_ENDPOINT) - nearest recommended. Keys fetched."
	;;
2)
	ask CONF "Path to the .conf file" ""
	[ -f "$CONF" ] || { echo "Not found: $CONF"; exit 1; }
	val() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$CONF" | head -1 | tr -d '\r'; }
	VPN_PRIVATE_KEY=$(val PrivateKey)
	VPN_PEER_PUBKEY=$(val PublicKey)
	VPN_ADDRESS=$(val Address | tr ',' '\n' | grep -m1 '\.' | tr -d ' ')
	dns=$(val DNS | tr ',' ' ')
	VPN_DNS1=$(echo "$dns" | awk '{print $1}'); VPN_DNS2=$(echo "$dns" | awk '{print $2}'); [ -n "$VPN_DNS2" ] || VPN_DNS2=$VPN_DNS1
	ep=$(val Endpoint); VPN_PORT=${ep##*:}; host=${ep%:*}
	if is_ip "$host"; then VPN_ENDPOINT=$host; else VPN_ENDPOINT=$(resolve "$host"); echo "Endpoint $host -> $VPN_ENDPOINT (the router needs an IP)"; fi
	m=$(val MTU); VPN_MTU=${m:-1380}
	ask VPN_IF "Short name for the VPN interface (letters only)" "vpn"
	;;
3)
	printf 'Your WireGuard private key: '; read_secret; VPN_PRIVATE_KEY=$sec
	ask VPN_PEER_PUBKEY "Server public key" ""
	ask VPN_ENDPOINT "Server IP address" ""
	ask VPN_PORT "Server port" "51820"
	ask VPN_ADDRESS "Your tunnel address (e.g. 10.5.0.2/16)" "10.5.0.2/16"
	ask VPN_DNS1 "VPN DNS server 1" "${VPN_DNS1:-103.86.96.100}"
	ask VPN_DNS2 "VPN DNS server 2" "${VPN_DNS2:-$VPN_DNS1}"
	ask VPN_MTU "MTU" "1380"
	ask VPN_IF "Short name for the VPN interface (letters only)" "${VPN_IF:-vpn}"
	;;
esac
is_ip "${VPN_ENDPOINT:-}" || warn "VPN endpoint '$VPN_ENDPOINT' is not an IP address - fix before deploying."

h "4/7 Wi-Fi networks"
echo "Each network gets its own subnet and firewall zone. '_nomap' keeps them out of Google's location database."
# Does the router already have a Main Wi-Fi with a password? (A fresh OpenWrt has none.)
MAIN_NOW=$(ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$ROUTER" 'for s in $(uci -q show wireless | grep "=wifi-iface$" | cut -d= -f1); do case "$(uci -q get $s.network)" in lan|wlan) e=$(uci -q get $s.encryption); [ "${e:-none}" != none ] && [ "$(uci -q get $s.disabled)" != 1 ] && uci -q get $s.ssid;; esac; done' 2>/dev/null | head -1) || MAIN_NOW=""
if [ -n "${MAIN_SSID:-}" ]; then
	ask MAIN_SSID "Main Wi-Fi name (your everyday network)" "$MAIN_SSID"; askpw MAIN_KEY "Main"
elif [ -n "$MAIN_NOW" ]; then
	echo "Your Main Wi-Fi '$MAIN_NOW' has a password; it's kept and moved onto its own isolated network."
	yesno CHMAIN "Change its name or password" n
	if [ "$CHMAIN" = 1 ]; then ask MAIN_SSID "Main Wi-Fi name" "$MAIN_NOW"; askpw MAIN_KEY "Main"; fi
else
	echo "No password-protected Main Wi-Fi found (normal on a fresh OpenWrt). Create your everyday network:"
	ask MAIN_SSID "Main Wi-Fi name" "Home_nomap"; askpw MAIN_KEY "Main"
fi
yesno SPLIT_MAIN_WIFI "Separate Main Wi-Fi from the Ethernet ports (recommended)" y
ask GUEST_SSID "Guest network name" "Guest_nomap"; askpw GUEST_KEY "Guest"
ask IOT_SSID "IoT network name (smart plugs, cameras)" "IoT_nomap"; askpw IOT_KEY "IoT"
ask TV_SSID "TV network name (streaming, bypasses VPN)" "TV_nomap"; askpw TV_KEY "TV"
for v in MAIN_SSID GUEST_SSID IOT_SSID TV_SSID; do s=""; eval "s=\$$v"; [ -n "$s" ] || continue; case "$s" in *_nomap) ;; *) warn "$s doesn't end in _nomap (it can be mapped to your address).";; esac; done

h "5/7 Ad, tracker and telemetry blocking"
echo "  1) Standard  - HaGeZi Pro (~200k), fits 128 MB routers"
echo "  2) Strict    - HaGeZi Pro++ (~250k+), needs 256 MB+ RAM"
echo "  3) Light     - HaGeZi Light (~70k), for 64 MB routers"
d=1; case "${BLOCK_LISTS:-}" in *pro.plus*) d=2;; *light*) d=3;; esac
ask BL "Choose" "$d"
case "$BL" in 2) base="hagezi:pro.plus";; 3) base="hagezi:light";; *) base="hagezi:pro";; esac
nat=""
yesno B_APPLE "Block Apple telemetry" y;           [ "$B_APPLE" = 1 ] && nat="$nat hagezi:native.apple"
yesno B_WIN "Block Windows/Office telemetry" y;    [ "$B_WIN" = 1 ] && nat="$nat hagezi:native.winoffice"
yesno B_ROKU "Block Roku TV telemetry" y;          [ "$B_ROKU" = 1 ] && nat="$nat hagezi:native.roku"
yesno B_AMZ "Block Amazon device telemetry" n;     [ "$B_AMZ" = 1 ] && nat="$nat hagezi:native.amazon"
yesno B_SAM "Block Samsung TV telemetry" n;        [ "$B_SAM" = 1 ] && nat="$nat hagezi:native.samsung"
yesno B_LG "Block LG TV telemetry" n;              [ "$B_LG" = 1 ] && nat="$nat hagezi:native.lgwebos"
BLOCK_LISTS="$base hagezi:doh$nat"

h "6/7 Phone: VPN back to home from anywhere (optional)"
yesno ENABLE_PHONE_VPN "Set up a WireGuard server so your phone tunnels home" y
if [ "$ENABLE_PHONE_VPN" = 1 ]; then
	echo "Your phone finds home through a free DuckDNS name (duckdns.org, sign in, add a domain)."
	echo "Use a RANDOM name: anyone who knows it can look up your home IP. Suggestion: $(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom | head -c 14)"
	n=${DUCK_NAME:-}; [ "$n" = yourname ] && DUCK_NAME=""
	ask DUCK_NAME "DuckDNS name (without .duckdns.org; Enter = skip the phone VPN for now)" ""
	DUCK_NAME=$(printf '%s' "$DUCK_NAME" | sed 's/\.duckdns\.org$//')
	if [ -z "$DUCK_NAME" ]; then ENABLE_PHONE_VPN=0; echo "Skipping the phone VPN. Re-run ./setup.sh any time to add it."; fi
fi
if [ "$ENABLE_PHONE_VPN" = 1 ]; then
	t=${DUCK_TOKEN:-}; case "$t" in PASTE*) t="";; esac
	if [ -n "$t" ]; then printf 'DuckDNS token (Enter = keep current): '; else printf 'DuckDNS token: '; fi
	read_secret; [ -n "$sec" ] && DUCK_TOKEN=$sec || DUCK_TOKEN=$t
	ENDPOINT="$DUCK_NAME.duckdns.org"
	yesno ISOLATE "Phone gets internet only (no access to home devices or router) - recommended" y
	echo "  1) iPhone  - always-on profile (all traffic incl. Wi-Fi Calling, auto-off on home Wi-Fi)"
	echo "  2) Android / other - QR code for the WireGuard app"
	ask PHONE_TYPE "Phone type" "${PHONE_TYPE:-1}"
	[ "$PHONE_TYPE" = 1 ] && ask HOME_SSID "Main Wi-Fi name, where the tunnel turns off (Enter = never off)" "${HOME_SSID:-}"
fi

h "7/7 Lockdown"
echo "Router admin will only work from this computer (by IP + MAC), over Ethernet."
echo "banIP blocks known botnet C2 / hijacked / compromised IPs on the WAN and the VPN."
ask BANIP_FEEDS "banIP feeds" "${BANIP_FEEDS:-feodo spamhaus etcompromised}"

# ---------------------------------------------------------------------------
cat > settings.env <<EOF
# Written by setup.sh on $(date +%F). Holds secrets: git-ignored, chmod 600.
# Re-run ./setup.sh to change answers, or edit by hand (see settings.example.env).
ROUTER="$(q "$ROUTER")"
VPN_IF="$(q "${VPN_IF:-vpn}")"
VPN_PRIVATE_KEY="$(q "$VPN_PRIVATE_KEY")"
VPN_ADDRESS="$(q "$VPN_ADDRESS")"
VPN_PEER_PUBKEY="$(q "$VPN_PEER_PUBKEY")"
VPN_ENDPOINT="$(q "$VPN_ENDPOINT")"
VPN_PORT="$(q "$VPN_PORT")"
VPN_DNS1="$(q "$VPN_DNS1")"
VPN_DNS2="$(q "$VPN_DNS2")"
VPN_MTU="$(q "$VPN_MTU")"
RADIO="$(q "${RADIO:-radio0}")"
COUNTRY="$(q "$COUNTRY")"
SPLIT_MAIN_WIFI="$SPLIT_MAIN_WIFI"
MAIN_SSID="$(q "${MAIN_SSID:-}")"; MAIN_KEY="$(q "${MAIN_KEY:-}")"; MAIN_ENC="$(q "${MAIN_ENC:-sae-mixed}")"
GUEST_SSID="$(q "$GUEST_SSID")"; GUEST_KEY="$(q "$GUEST_KEY")"; GUEST_ENC="$(q "${GUEST_ENC:-sae-mixed}")"
IOT_SSID="$(q "$IOT_SSID")"; IOT_KEY="$(q "$IOT_KEY")"; IOT_ENC="$(q "${IOT_ENC:-psk2}")"
TV_SSID="$(q "$TV_SSID")"; TV_KEY="$(q "$TV_KEY")"; TV_ENC="$(q "${TV_ENC:-sae-mixed}")"
BLOCK_LISTS="$(q "$BLOCK_LISTS")"
ENABLE_PHONE_VPN="$ENABLE_PHONE_VPN"
PHONE_TYPE="$(q "${PHONE_TYPE:-1}")"
WG_PORT="$(q "${WG_PORT:-51821}")"
WG_ALT_PORT="$(q "${WG_ALT_PORT-443}")"
WG_MTU="$(q "${WG_MTU:-1280}")"
WG_NET="$(q "${WG_NET:-192.168.40}")"
PEER_NAME="$(q "${PEER_NAME:-phone}")"
ISOLATE="${ISOLATE:-1}"
FULL_TUNNEL="${FULL_TUNNEL:-1}"
DUCK_NAME="$(q "${DUCK_NAME:-}")"
DUCK_TOKEN="$(q "${DUCK_TOKEN:-}")"
ENDPOINT="$(q "${ENDPOINT:-}")"
IOS_PEER_NAME="$(q "${IOS_PEER_NAME:-iphone}")"
IOS_PEER_IP="$(q "${IOS_PEER_IP:-192.168.40.3}")"
HOME_SSID="$(q "${HOME_SSID:-}")"
ADMIN_IP="$(q "${ADMIN_IP:-}")"
ADMIN_MAC="$(q "${ADMIN_MAC:-}")"
BANIP_FEEDS="$(q "$BANIP_FEEDS")"
EOF
chmod 600 settings.env
h "Saved settings.env (private, git-ignored)"
if [ -n "$GENERATED" ]; then
	b "Generated Wi-Fi passwords - write these down or store them in a password manager:"
	printf '%b\n' "$GENERATED"
	echo "(They're also in settings.env.)"
fi

if ! ./deploy.sh --check; then echo; echo "Fix the items above (re-run ./setup.sh), then: ./deploy.sh all"; exit 1; fi

echo
yesno RUN_AUDIT "Run a read-only audit of the router now" y
[ "$RUN_AUDIT" = 1 ] && ./deploy.sh audit
echo
b "Ready to deploy. A full backup runs first. Wi-Fi devices will reconnect; keep this computer on Ethernet."
yesno GO "Deploy now (./deploy.sh all)" n
if [ "$GO" = 1 ]; then
	./deploy.sh all
	if [ "$ENABLE_PHONE_VPN" = 1 ]; then
		yesno PH "Set up your phone now" y
		if [ "$PH" = 1 ]; then if [ "$PHONE_TYPE" = 1 ]; then ./deploy.sh 09; else ./deploy.sh 05; fi; fi
	fi
else
	echo "Later:  ./deploy.sh all"
	[ "$ENABLE_PHONE_VPN" = 1 ] && echo "        then ./deploy.sh 09 (iPhone) or ./deploy.sh 05 (QR code) for your phone"
	true
fi
