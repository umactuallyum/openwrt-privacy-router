#!/bin/sh
# Shared helpers. Sourced by the other scripts.
set -e
# Load user settings (repo-root settings.env) so scripts need no editing.
_REPO=$(cd "$(dirname "$0")/.." && pwd)
if [ -f "$_REPO/settings.env" ]; then . "$_REPO/settings.env"; fi
pkg_installed() { if command -v apk >/dev/null 2>&1; then apk info -e "$1" >/dev/null 2>&1; else opkg list-installed "$1" 2>/dev/null | grep -q .; fi; }
pkg_install() {
	if command -v apk >/dev/null 2>&1; then apk update >/dev/null 2>&1; apk add "$@"
	else opkg update >/dev/null 2>&1; opkg install "$@"; fi
}
need_pkgs() { missing=""; for p in "$@"; do pkg_installed "$p" || missing="$missing $p"; done; [ -z "$missing" ] || pkg_install $missing; }
say() { printf '\n==> %s\n' "$*"; }
# Print the uci section of the firewall zone with this name (empty if none)
zone_sec() { for s in $(uci show firewall | grep "=zone$" | cut -d= -f1); do [ "$(uci -q get $s.name)" = "$1" ] && { echo "$s"; return; }; done; true; }
# Add a forwarding src->dest unless it already exists
add_fwd() {
	for s in $(uci show firewall | grep "=forwarding$" | cut -d= -f1); do
		[ "$(uci -q get $s.src)" = "$1" ] && [ "$(uci -q get $s.dest)" = "$2" ] && return 0
	done
	uci add firewall forwarding >/dev/null
	uci set firewall.@forwarding[-1].src="$1"
	uci set firewall.@forwarding[-1].dest="$2"
}
# Delete forwarding src->dest if present
del_fwd() { for s in $(uci show firewall | grep "=forwarding$" | cut -d= -f1); do [ "$(uci -q get $s.src)" = "$1" ] && [ "$(uci -q get $s.dest)" = "$2" ] && uci delete $s; done; true; }
# Stop if this SSH session comes from a Wi-Fi client (the step would lock it out)
require_wired() {
	ip_from=$(echo "${SSH_CLIENT:-}" | cut -d' ' -f1)
	[ -n "$ip_from" ] || return 0
	mac=$(ip neigh show "$ip_from" | awk '{for(i=1;i<NF;i++) if($i=="lladdr") print $(i+1)}')
	[ -n "$mac" ] || return 0
	for d in /sys/class/net/phy*-ap*; do
		[ -e "$d" ] || continue
		if iw dev "${d##*/}" station get "$mac" >/dev/null 2>&1; then
			echo "You are connected over Wi-Fi (${d##*/}). Run this step from a computer on an Ethernet port."; exit 1
		fi
	done
	echo "Connected from $ip_from (wired) - ok"
}
