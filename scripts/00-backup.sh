#!/bin/sh
# Back up the whole /etc/config (and a few extra files) before changing anything.
# Restore one file with:   cp /root/backup-<stamp>/config/<file> /etc/config/ && reload_config
# Full restore:            sysupgrade -r /root/backup-<stamp>/full.tar.gz && reboot
set -e
STAMP=$(date +%Y%m%d-%H%M%S)
B=/root/backup-$STAMP
mkdir -p "$B"
cp -a /etc/config "$B/config"
sysupgrade -b "$B/full.tar.gz" >/dev/null 2>&1 || true
chmod -R go-rwx "$B"
echo "Backup written to $B"
echo "It contains private keys and Wi-Fi passwords. Copy it off the router with:"
echo "  scp -O -r root@192.168.1.1:$B ."
echo "then delete it from the router when you're done:  rm -rf $B"
