#!/system/bin/sh
# Magisk calls this when the module is removed.

case "$0" in
    */*) MODDIR=${0%/*} ;;
    *)   MODDIR=$(pwd) ;;
esac
[ -n "$MODDIR" ] || MODDIR=/data/adb/modules/private_dns_auto_toggle

# shellcheck disable=SC1091
. "$MODDIR/common.sh"

# Kill the supervisor too, or it would resurrect the watcher after removal.
stop_daemon

# Restore the user's Private DNS setting so nothing is left disabled.
load_config
if [ "$RESTORE_ON_EXIT" = true ]; then
    restore_dns
fi

rm -f "$PID_FILE" "$SUP_PID_FILE" "$STATE_FILE" "$FLAG_FILE" "$LOGCAT_PID_FILE" \
    "$SAFETY_PID_FILE" "$IFACE_PID_FILE" "$FIFO_FILE" "$HEARTBEAT_FILE"
rm -rf "$RECONCILE_LOCK_DIR" "$SUP_LOCK_DIR"
rm -f "$STATE_FILE".tmp.* 2>/dev/null
