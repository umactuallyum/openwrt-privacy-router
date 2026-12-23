#!/bin/sh
# One-command deploy from your computer (Linux/macOS/WSL) to an OpenWrt router.
#
#   ./setup.sh                              # guided: asks questions, writes settings.env, deploys
#   (or) cp settings.example.env settings.env and edit it by hand
#   ./deploy.sh --check                     # validate settings.env only
#   ./deploy.sh audit                       # read-only check, changes nothing
#   ./deploy.sh all                         # 00 01 02 03 04 06 07 08 10 11
#   ./deploy.sh 03 08                       # just some steps
#   ./deploy.sh -n all                      # dry run: show what would run
#
# Steps: 00 backup | 01 vpn+killswitch | 02 segmentation | 03 dns+adblock
#        04 wg-server | 05 phone-qr | 06 duckdns | 07 harden | 08 monitoring | 10 wifi-no-admin | 11 lockdown
#        09 ios-profile | audit
# 00-backup runs automatically before any step that changes the router.
# Steps that restart networking (01, 02, 04) run detached on the router, so a
# dropped SSH session can't kill them halfway; deploy.sh follows their log.
set -e
cd "$(dirname "$0")"

DRY=0
[ "$1" = "-n" ] && { DRY=1; shift; }
[ $# -gt 0 ] || { sed -n '2,15p' "$0"; exit 1; }
[ -f settings.env ] || { echo "Missing settings.env. Run ./setup.sh (guided) or: cp settings.example.env settings.env"; exit 1; }
. ./settings.env
ROUTER="${ROUTER:-root@192.168.1.1}"
ENABLE_PHONE_VPN="${ENABLE_PHONE_VPN:-1}"

# ---- preflight: catch placeholders and invalid values BEFORE touching the router ----
ERR=0
bad() { echo "  ✗ $*"; ERR=1; }
ipv4() { echo "$1" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; }
check() {
	need="$*"
	has() { case " $need " in *" $1 "*) return 0;; esac; return 1; }
	if has 01; then
		case "${VPN_PRIVATE_KEY:-}" in ""|PASTE*) bad "VPN_PRIVATE_KEY not set";; esac
		case "${VPN_PEER_PUBKEY:-}" in ""|PASTE*) bad "VPN_PEER_PUBKEY not set";; esac
		ipv4 "${VPN_ENDPOINT:-}" || bad "VPN_ENDPOINT must be an IPv4 address (got '${VPN_ENDPOINT:-}')"
		echo "${VPN_IF:-x}" | grep -qE '^[a-z][a-z0-9]{0,9}$' || bad "VPN_IF must be short lowercase letters/digits"
	fi
	if has 02; then
		for n in GUEST IOT TV; do
			k=""; s=""; eval "k=\${${n}_KEY:-}; s=\${${n}_SSID:-}"
			case "$k" in ""|*CHANGE-ME*) bad "${n}_KEY not set";; *) [ ${#k} -ge 8 ] && [ ${#k} -le 63 ] || bad "${n}_KEY must be 8-63 characters";; esac
			[ -n "$s" ] && [ ${#s} -le 32 ] || bad "${n}_SSID must be 1-32 characters"
		done
		if [ -n "${MAIN_SSID:-}" ]; then
			k=${MAIN_KEY:-}; [ ${#k} -ge 8 ] && [ ${#k} -le 63 ] || bad "MAIN_KEY must be 8-63 characters"
			[ ${#MAIN_SSID} -le 32 ] || bad "MAIN_SSID must be 1-32 characters"
		fi
	fi
	if has 06; then
		case "${DUCK_NAME:-}" in ""|yourname) bad "DUCK_NAME not set";; esac
		case "${DUCK_TOKEN:-}" in ""|PASTE*) bad "DUCK_TOKEN not set";; esac
	fi
	if has 05 || has 09; then
		case "${ENDPOINT:-}" in ""|yourname*|.duckdns.org) bad "ENDPOINT (DuckDNS name) not set";; esac
	fi
	return 0
}
if [ "$1" = "--check" ]; then
	all="01 02 03 07 08 10 11"; [ "$ENABLE_PHONE_VPN" = 1 ] && all="$all 04 05 06 09"
	check $all
	[ $ERR = 0 ] && { echo "settings.env looks good."; exit 0; } || exit 1
fi

STEPS=""
for a in "$@"; do
	case "$a" in
		all) if [ "$ENABLE_PHONE_VPN" = 1 ]; then STEPS="$STEPS 01 02 03 04 06 07 08 10 11"; else STEPS="$STEPS 01 02 03 07 08 10 11"; fi;;
		audit|0[0-9]|10|11) STEPS="$STEPS $a";;
		*) echo "Unknown step: $a"; exit 1;;
	esac
done
needs_backup=0
for s in $STEPS; do case "$s" in audit|00) ;; *) needs_backup=1;; esac; done
[ $needs_backup = 1 ] && STEPS="00 $STEPS"

file_for() { [ "$1" = audit ] && echo audit.sh || (cd scripts && ls "$1"-*.sh 2>/dev/null | head -1); }
for s in $STEPS; do [ -n "$(file_for $s)" ] || { echo "No script for step $s"; exit 1; }; done

check $STEPS
[ $ERR = 0 ] || { echo "Fix settings.env first (or re-run ./setup.sh)."; exit 1; }

echo "Router: $ROUTER"
echo "Steps:  $(for s in $STEPS; do printf '%s ' "$(file_for $s)"; done)"
[ $DRY = 1 ] && exit 0

CM="$HOME/.ssh/cm-privacy-router-%r@%h:%p"
SSH="ssh -o ControlMaster=auto -o ControlPath=$CM -o ControlPersist=120 -o ServerAliveInterval=5 -o ServerAliveCountMax=3"
R=/tmp/privacy-router
cleanup() { $SSH -n "$ROUTER" "rm -rf $R" 2>/dev/null || true; }
trap cleanup EXIT

echo "==> Copying scripts to $ROUTER:$R (RAM only)"
tar cf - scripts files settings.env | $SSH "$ROUTER" "mkdir -p $R && tar xf - -C $R && chmod 600 $R/settings.env"

run_attached() { $SSH -t "$ROUTER" "cd $R/scripts && sh ./$1"; }

run_detached() {
	log="$R/$1.log"
	$SSH -n "$ROUTER" "cd $R/scripts && ( trap '' HUP; sh ./$1 > $log 2>&1; echo \"__EXIT=\$?\" >> $log ) < /dev/null > /dev/null 2>&1 &"
	seen=0; tries=0
	while :; do
		sleep 3
		out=$($SSH -n "$ROUTER" "cat $log 2>/dev/null" 2>/dev/null) || { tries=$((tries+1)); [ $tries -gt 40 ] && { echo "Lost contact with router for 2 min."; exit 1; }; echo "   (waiting for router...)"; continue; }
		tries=0
		printf '%s\n' "$out" | tail -n +$((seen+1)) | grep -v '^__EXIT=' || true
		seen=$(printf '%s\n' "$out" | wc -l)
		code=$(printf '%s\n' "$out" | sed -n 's/^__EXIT=//p')
		[ -n "$code" ] && { [ "$code" = 0 ] && return 0 || { echo "Step $1 failed (exit $code)"; exit 1; }; }
	done
}

for s in $STEPS; do
	f=$(file_for "$s")
	echo; echo "################ $f ################"
	case "$s" in
		01|02|04) run_detached "$f";;
		*) run_attached "$f";;
	esac
	if [ "$s" = 11 ]; then
		echo "==> Proving admin access still works with a NEW SSH connection, then confirming"
		if ssh -n -o ControlPath=none -o ConnectTimeout=10 "$ROUTER" "touch /tmp/lockdown-ok"; then
			echo "   confirmed - lockdown kept."
		else
			echo "   NEW SSH LOGIN FAILED - the lockdown rolls back automatically within 5 minutes."; exit 1
		fi
	fi
done
echo; echo "Done. Run './deploy.sh audit' any time to re-check."
