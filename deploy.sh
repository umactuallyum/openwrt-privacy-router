#!/bin/sh
# One-command deploy from your computer (Linux/macOS/WSL) to an OpenWrt router.
#
#   cp settings.example.env settings.env   # fill in your values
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
[ -f settings.env ] || { echo "Missing settings.env:  cp settings.example.env settings.env  (then edit it)"; exit 1; }
. ./settings.env
ROUTER="${ROUTER:-root@192.168.1.1}"

STEPS=""
for a in "$@"; do
	case "$a" in
		all) STEPS="$STEPS 01 02 03 04 06 07 08 10 11";;
		audit|0[0-9]|10|11) STEPS="$STEPS $a";;
		*) echo "Unknown step: $a"; exit 1;;
	esac
done
needs_backup=0
for s in $STEPS; do case "$s" in audit|00) ;; *) needs_backup=1;; esac; done
[ $needs_backup = 1 ] && STEPS="00 $STEPS"

file_for() { [ "$1" = audit ] && echo audit.sh || (cd scripts && ls "$1"-*.sh 2>/dev/null | head -1); }
for s in $STEPS; do [ -n "$(file_for $s)" ] || { echo "No script for step $s"; exit 1; }; done

echo "Router: $ROUTER"
echo "Steps:  $(for s in $STEPS; do printf '%s ' "$(file_for $s)"; done)"
[ $DRY = 1 ] && exit 0

CM="$HOME/.ssh/cm-privacy-router-%r@%h:%p"
SSH="ssh -o ControlMaster=auto -o ControlPath=$CM -o ControlPersist=120 -o ServerAliveInterval=5 -o ServerAliveCountMax=3"
R=/tmp/privacy-router
cleanup() { $SSH "$ROUTER" "rm -rf $R" 2>/dev/null || true; }
trap cleanup EXIT

echo "==> Copying scripts to $ROUTER:$R (RAM only)"
tar cf - scripts files settings.env | $SSH "$ROUTER" "mkdir -p $R && tar xf - -C $R && chmod 600 $R/settings.env"

run_attached() { $SSH -t "$ROUTER" "cd $R/scripts && sh ./$1"; }

run_detached() {
	log="$R/$1.log"
	$SSH "$ROUTER" "cd $R/scripts && ( trap '' HUP; sh ./$1 > $log 2>&1; echo \"__EXIT=\$?\" >> $log ) < /dev/null > /dev/null 2>&1 &"
	seen=0; tries=0
	while :; do
		sleep 3
		out=$($SSH "$ROUTER" "cat $log 2>/dev/null" 2>/dev/null) || { tries=$((tries+1)); [ $tries -gt 40 ] && { echo "Lost contact with router for 2 min."; exit 1; }; echo "   (waiting for router...)"; continue; }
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
done
echo; echo "Done. Run './deploy.sh audit' any time to re-check."
