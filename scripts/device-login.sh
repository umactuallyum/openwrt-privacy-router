#!/bin/sh
# Give every device its own WireGuard login on the home router (second phone, tablet,
# travel router), and remove one when a device is lost. Run after 04-wg-server.sh.
#
# From your computer (no files are left on the router):
#   ssh root@192.168.1.1 'sh -s list'                                < scripts/device-login.sh
#   ssh root@192.168.1.1 'sh -s add travel-pi 192.168.40.6 PUBKEY'   < scripts/device-login.sh
#   ssh root@192.168.1.1 'sh -s remove travel-pi'                    < scripts/device-login.sh
#
# Only the device's PUBLIC key is needed, so its private key never leaves the device.
# Changes apply live: other devices stay connected.
IF="${WG_IF:-vpnserver}"
sections() { uci -q show network | sed -n "s/^\(network\.[^=.]*\)=wireguard_$IF\$/\1/p"; }
find_name() { for s in $(sections); do [ "$(uci -q get "$s.description")" = "$1" ] && echo "$s"; done; }
die() { echo "STOP: $*"; exit 1; }
uci -q get "network.$IF" >/dev/null || die "no WireGuard server '$IF' here. Run 04-wg-server.sh first."
case "$1" in
list)
	now=$(date +%s)
	for s in $(sections); do
		k=$(uci -q get "$s.public_key")
		t=$(wg show "$IF" latest-handshakes | awk -v k="$k" '$1==k{print $2}')
		if [ "${t:-0}" -gt 0 ]; then seen="last seen $(((now - t) / 60)) min ago"; else seen="not seen since the last restart"; fi
		echo "$(uci -q get "$s.description")  $(uci -q get "$s.allowed_ips")  $seen"
	done ;;
add)
	name=$2; ip=$3; key=$4
	echo "$name" | grep -qE '^[A-Za-z0-9_-]{1,32}$' || die "name: letters, numbers, - and _ only"
	echo "$ip" | grep -qE '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' || die "address: for example 192.168.40.6"
	echo "$key" | grep -qE '^[A-Za-z0-9+/]{43}=$' || die "that is not a WireGuard public key"
	[ -z "$(find_name "$name")" ] || die "'$name' already exists"
	for s in $(sections); do
		case " $(uci -q get "$s.allowed_ips") " in *" $ip/32 "*) die "$ip is already used" ;; esac
		[ "$(uci -q get "$s.public_key")" != "$key" ] || die "that key is already used: one key per device"
	done
	s=$(uci add network "wireguard_$IF")
	uci set "network.$s.description=$name"
	uci set "network.$s.public_key=$key"
	uci add_list "network.$s.allowed_ips=$ip/32"
	uci commit network
	wg set "$IF" peer "$key" allowed-ips "$ip/32"
	echo "Added $name ($ip). Server public key: $(wg show "$IF" public-key)" ;;
remove)
	s=$(find_name "$2")
	[ "$(echo "$s" | wc -w)" -eq 1 ] || die "expected exactly one login named '$2'"
	k=$(uci -q get "$s.public_key")
	uci delete "$s"
	uci commit network
	wg set "$IF" peer "$k" remove
	echo "Removed $2. Its key no longer works." ;;
*) echo "Use: list | add NAME ADDRESS PUBLIC_KEY | remove NAME"; exit 1 ;;
esac
