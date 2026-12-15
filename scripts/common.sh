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
