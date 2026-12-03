#!/system/bin/sh
# Runs the watcher once on demand (Magisk app "Action" button).

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *)   MODDIR=$(pwd) ;;
esac
[ -n "$MODDIR" ] || MODDIR=/data/adb/modules/private_dns_auto_toggle

# shellcheck disable=SC1091
. "$MODDIR/common.sh"

load_config
run_once

# The daemon loaded its config at start, so a config edit would otherwise not
# take effect until a reboot. Restart it after the one-shot check.
log_msg "action: restarting daemon to apply the current config"
stop_daemon
start_daemon
