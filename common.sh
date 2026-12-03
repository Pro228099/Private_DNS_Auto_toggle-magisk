#!/system/bin/sh
# Private DNS Auto Toggle — shared helpers, config and the toggle watcher.
# Sourced by service.sh and action.sh. Kept POSIX-sh clean (mksh on Android).

# A service started at boot can inherit a near-empty PATH, which would make plain
# sed/grep/cat/date calls fail and silently break VPN detection. Coreutils live
# in /system/bin, so guarantee they resolve.
PATH="/system/bin:/system/xbin:/vendor/bin:${PATH:-/sbin:/su/bin}"
export PATH

MODDIR="${MODDIR:-/data/adb/modules/private_dns_auto_toggle}"
# Directory the library itself lives in. Usually the same as MODDIR, but kept
# separate so a launcher can source common.sh from a path other than the module
# dir (the detached daemon re-sources this file).
LIB_DIR="${LIB_DIR:-$MODDIR}"
CONF_FILE="${CONF_FILE:-/data/adb/private_dns_auto_toggle.conf}"
STATE_FILE="${STATE_FILE:-/data/adb/private_dns_auto_toggle.state}"
FLAG_FILE="${FLAG_FILE:-/data/adb/private_dns_auto_toggle.vpn}"
PID_FILE="${PID_FILE:-/data/adb/private_dns_auto_toggle.pid}"
SUP_PID_FILE="${SUP_PID_FILE:-/data/adb/private_dns_auto_toggle.supervisor.pid}"
SUP_LOCK_DIR="${SUP_LOCK_DIR:-/data/adb/private_dns_auto_toggle.supervisor.lock}"
RECONCILE_LOCK_DIR="${RECONCILE_LOCK_DIR:-/data/adb/private_dns_auto_toggle.reconcile.lock}"
SAFETY_PID_FILE="${SAFETY_PID_FILE:-/data/adb/private_dns_auto_toggle.safety.pid}"
IFACE_PID_FILE="${IFACE_PID_FILE:-/data/adb/private_dns_auto_toggle.iface.pid}"
LOGCAT_PID_FILE="${LOGCAT_PID_FILE:-/data/adb/private_dns_auto_toggle.logcat.pid}"
HEARTBEAT_FILE="${HEARTBEAT_FILE:-/data/adb/private_dns_auto_toggle.heartbeat}"
FIFO_FILE="${FIFO_FILE:-/data/adb/private_dns_auto_toggle.fifo}"
LOG_FILE="${LOG_FILE:-/data/adb/private_dns_auto_toggle.log}"

# Absolute paths: PATH may be empty for the first seconds after boot.
[ -x /system/bin/settings ] && SETTINGS_BIN=/system/bin/settings
[ -x /system/bin/getprop ] && GETPROP_BIN=/system/bin/getprop
[ -x /system/bin/dumpsys ] && DUMPSYS_BIN=/system/bin/dumpsys
[ -x /system/bin/logcat ] && LOGCAT_BIN=/system/bin/logcat
[ -x /system/bin/sleep ] && SLEEP_BIN=/system/bin/sleep
[ -x /system/bin/mkfifo ] && MKFIFO_BIN=/system/bin/mkfifo
[ -x /system/bin/setsid ] && SETSID_BIN=/system/bin/setsid
[ -x /system/bin/timeout ] && TIMEOUT_BIN=/system/bin/timeout
[ -x /system/bin/sh ] && SHELL_PATH=/system/bin/sh
SETTINGS_BIN="${SETTINGS_BIN:-settings}"
GETPROP_BIN="${GETPROP_BIN:-getprop}"
DUMPSYS_BIN="${DUMPSYS_BIN:-dumpsys}"
LOGCAT_BIN="${LOGCAT_BIN:-logcat}"
SLEEP_BIN="${SLEEP_BIN:-sleep}"
MKFIFO_BIN="${MKFIFO_BIN:-mkfifo}"
SETSID_BIN="${SETSID_BIN:-setsid}"
TIMEOUT_BIN="${TIMEOUT_BIN:-timeout}"
SHELL_PATH="${SHELL_PATH:-/system/bin/sh}"
SYSFS_NET="${SYSFS_NET:-/sys/class/net}"
NETDEV_FILE="${NETDEV_FILE:-/proc/net/dev}"

# Human-readable reason for the last is_vpn_active result (for logging).
LAST_TRANSPORTS=""

# Defaults (overridable from the config file).
INTERVAL=5
POLL_INTERVAL=5
POLL_INTERVAL_ACTIVE=3
POLL_FULL_INTERVAL=10
IFACE_WATCH=1
SUPERVISOR_INTERVAL=5
CHECK_INTERVAL=10
SETTLE=1
EVENT_WAIT=3
DUMPSYS_TIMEOUT=5
LOG_MAX_BYTES=262144
EVENT_MODE=true
AUTO_START=true
RESTORE_ON_EXIT=true
DNS_MODE=off
LOG=true
DRY_RUN=false

log_msg() {
    [ "$LOG" = true ] || return 0
    if [ "${LOG_MAX_BYTES:-0}" -gt 0 ] 2>/dev/null && [ -f "$LOG_FILE" ]; then
        [ "$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)" -gt "$LOG_MAX_BYTES" ] \
            && mv -f "$LOG_FILE" "$LOG_FILE.1" 2>/dev/null
    fi
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOG_FILE"
}

# Config is user-editable, so a typo must not turn into a busy loop or a broken
# sleep/arithmetic expression. Invalid values fall back to the built-in defaults.
valid_pos_int() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    [ "$1" -gt 0 ] 2>/dev/null
}
valid_nonneg_int() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    return 0
}

load_config() {
    if [ -f "$CONF_FILE" ]; then
        # shellcheck disable=SC1090
        . "$CONF_FILE"
    fi
    valid_pos_int "$INTERVAL" || INTERVAL=5
    valid_pos_int "$POLL_INTERVAL" || POLL_INTERVAL=5
    valid_pos_int "$POLL_INTERVAL_ACTIVE" || POLL_INTERVAL_ACTIVE=3
    valid_pos_int "$POLL_FULL_INTERVAL" || POLL_FULL_INTERVAL=10
    valid_pos_int "$IFACE_WATCH" || IFACE_WATCH=1
    valid_pos_int "$SUPERVISOR_INTERVAL" || SUPERVISOR_INTERVAL=5
    valid_nonneg_int "$CHECK_INTERVAL" || CHECK_INTERVAL=10
    valid_nonneg_int "$SETTLE" || SETTLE=1
    valid_nonneg_int "$EVENT_WAIT" || EVENT_WAIT=3
    valid_nonneg_int "$DUMPSYS_TIMEOUT" || DUMPSYS_TIMEOUT=5
    valid_nonneg_int "$LOG_MAX_BYTES" || LOG_MAX_BYTES=262144
    case "$DNS_MODE" in off|opportunistic|hostname) ;; *) DNS_MODE=off ;; esac
    case "$LOG" in true|false) ;; *) LOG=true ;; esac
    case "$DRY_RUN" in true|false) ;; *) DRY_RUN=false ;; esac
    case "$EVENT_MODE" in true|false) ;; *) EVENT_MODE=true ;; esac
    case "$AUTO_START" in true|false) ;; *) AUTO_START=true ;; esac
    case "$RESTORE_ON_EXIT" in true|false) ;; *) RESTORE_ON_EXIT=true ;; esac
}

settings_get() {
    "$SETTINGS_BIN" get "$1" "$2" 2>/dev/null | tr -d '\r'
}

# Write a setting and verify it stuck. `settings put` can fail silently (SELinux
# denial on some ROMs, provider not ready right after boot), which used to make
# the log claim success while Private DNS never actually changed. Retry once and
# report truthfully via the return code.
settings_put() {
    local tries=0
    while [ "$tries" -lt 2 ]; do
        "$SETTINGS_BIN" put "$1" "$2" "$3" >/dev/null 2>&1
        [ "$(settings_get "$1" "$2")" = "$3" ] && return 0
        tries=$((tries + 1))
        [ "$tries" -lt 2 ] && "$SLEEP_BIN" 1
    done
    return 1
}

# Run `dumpsys connectivity` with a bounded wait when `timeout` is available.
# A hung dumpsys would otherwise block the safety loop indefinitely.
run_dumpsys() {
    if [ "${DUMPSYS_TIMEOUT:-0}" -gt 0 ] 2>/dev/null \
        && command -v "$TIMEOUT_BIN" >/dev/null 2>&1; then
        "$TIMEOUT_BIN" "$DUMPSYS_TIMEOUT" "$DUMPSYS_BIN" connectivity 2>/dev/null
    else
        "$DUMPSYS_BIN" connectivity 2>/dev/null
    fi
}

# Names of interfaces that only exist while a VpnService tunnel is up.
vpn_iface_name() {
    case "$1" in
        tun[0-9]*|ppp[0-9]*|pptp[0-9]*|tap[0-9]*|wg[0-9]*|ipsec[0-9]*|vpn[0-9]*) return 0 ;;
    esac
    return 1
}

# True when a VPN tunnel is active. Any of several independent signals counts;
# LAST_TRANSPORTS records which one matched. Detection is deliberately broad so
# it works across ROMs whose `dumpsys` output differs:
#   - a tun/ppp/pptp/tap/wg/ipsec interface exists in /sys/class/net or /proc/net/dev
#     (these interfaces only exist while a VpnService tunnel is up);
#   - a "Transports:" field anywhere lists the VPN token ('&'-separated);
#   - a "NetworkAgentInfo [VPN" block or a "type: VPN" line is present.
# The bare word "VPN" is never grepped, because every network prints "NOT_VPN"
# among its capabilities.
is_vpn_active() { vpn_active full; }

# $1 = fast | full. The "full" check also runs `dumpsys connectivity`, which on a
# real device can take several seconds. Detection of a proven-up interface (the
# common exit for `up`) is cheap, but a *miss* always had to reach `dumpsys`
# because a VPN can be up with no interface visible to us. The event path asks
# for "fast" so it can settle quickly without paying that cost; the timer paths
# keep "full" to stay exhaustive.
vpn_active() {
    local mode="$1" iface dev dump transports active iface_seen=0

    # 1a) sysfs: the interface's mere existence means a tunnel is up. operstate is
    #     ignored because some kernels report "unknown" for a working tunnel.
    if [ -d "$SYSFS_NET" ]; then
        for iface in "$SYSFS_NET"/*; do
            [ -e "$iface" ] || continue
            iface="${iface##*/}"
            iface_seen=1
            if vpn_iface_name "$iface"; then
                LAST_TRANSPORTS="iface $iface"
                return 0
            fi
        done
    fi

    # 1b) /proc/net/dev: same signal, works even if /sys is restricted. Header
    #     lines have no colon and must not count as an interface.
    if [ -r "$NETDEV_FILE" ]; then
        while read -r dev; do
            case "$dev" in *:*) ;; *) continue ;; esac
            dev="${dev%%:*}"
            dev="${dev##* }"
            [ -n "$dev" ] || continue
            iface_seen=1
            if vpn_iface_name "$dev"; then
                LAST_TRANSPORTS="netdev $dev"
                return 0
            fi
        done < "$NETDEV_FILE"
    fi

    if [ "$mode" = fast ]; then
        # No tunnel interface visible. A log event already told us the state, so
        # skip the slow `dumpsys` and report "not active" at face value.
        LAST_TRANSPORTS="fast: no iface"
        return 1
    fi

    dump="$(run_dumpsys)"

    # 2) every "Transports:" field, one per line; VPN is an '&'-separated token.
    transports="$(printf '%s\n' "$dump" \
        | sed -n 's/.*Transports:[[:space:]]*\([^[:space:]]*\).*/\1/p')"
    for active in $transports; do
        case "$active" in
            VPN|VPN\&*|*\&VPN|*\&VPN\&*)
                LAST_TRANSPORTS="transports: $active"
                return 0
                ;;
        esac
    done

    # 3) a VPN network block, whatever exact spelling the ROM uses. This is the
    #    flimsiest signal: some ROMs keep printing the block for a while after the
    #    tunnel is gone, which would keep the module thinking the VPN is up and
    #    block the restore. So only trust it when we could not read the interface
    #    list at all -- a live VpnService always has a tunnel interface, so an
    #    empty, readable list is stronger evidence than a leftover block.
    if [ "$iface_seen" = 0 ]; then
        case "$dump" in
            *"NetworkAgentInfo [VPN"*) LAST_TRANSPORTS="agent: NetworkAgentInfo [VPN"; return 0 ;;
            *"type: VPN"*)            LAST_TRANSPORTS="agent: type VPN"; return 0 ;;
        esac
    fi

    active="$(printf '%s\n' "$transports" | head -n 1)"
    LAST_TRANSPORTS="conn: ${active:-none}"
    return 1
}

save_state() {
    local tmp="${STATE_FILE}.tmp.$$"
    {
        echo "mode=$(settings_get global private_dns_mode)"
        echo "specifier=$(settings_get global private_dns_specifier)"
    } > "$tmp" 2>/dev/null && mv -f "$tmp" "$STATE_FILE" 2>/dev/null || rm -f "$tmp"
}

# Durable "this module is holding Private DNS off" marker, kept inside the state
# file next to the saved preference. The flag file alone is not enough: it is
# deleted on every watcher restart and can be lost to a crash, and without either
# signal the disconnect path would never put Private DNS back.
state_mark_managed() {
    local tmp="${STATE_FILE}.tmp.$$"
    [ -f "$STATE_FILE" ] || return 0
    grep -q '^mode=' "$STATE_FILE" 2>/dev/null || return 0
    grep -q '^managed=' "$STATE_FILE" 2>/dev/null && return 0
    { cat "$STATE_FILE"; echo "managed=1"; } > "$tmp" 2>/dev/null \
        && mv -f "$tmp" "$STATE_FILE" 2>/dev/null || rm -f "$tmp"
}

state_is_managed() {
    [ -f "$STATE_FILE" ] && grep -q '^managed=1' "$STATE_FILE" 2>/dev/null
}

state_clear_managed() {
    local tmp="${STATE_FILE}.tmp.$$"
    [ -f "$STATE_FILE" ] || return 0
    grep -v '^managed=' "$STATE_FILE" > "$tmp" 2>/dev/null \
        && mv -f "$tmp" "$STATE_FILE" 2>/dev/null || rm -f "$tmp"
}

# Save the user's real preference whenever the module is not currently holding
# Private DNS off. Both the flag and the durable marker mean "we hold it off", so
# the saved preference must not be overwritten then. When the user themselves
# turns Private DNS off between VPN sessions, that off must be saved and restored
# too -- otherwise a stale hostname preference would switch it back on later.
save_state_if_enabled() {
    local mode old
    if [ -f "$FLAG_FILE" ]; then
        state_mark_managed
        return 0
    fi
    state_is_managed && return 0
    mode="$(settings_get global private_dns_mode)"
    old="$(grep -m1 '^mode=' "$STATE_FILE" 2>/dev/null | cut -d= -f2)"
    save_state
    [ "$old" = "$mode" ] || log_msg "Saved Private DNS state: mode=$mode"
}

disable_dns() {
    if [ "$DRY_RUN" = true ]; then
        log_msg "DRY-RUN: would set private_dns_mode=$DNS_MODE"
        return 0
    fi
    save_state_if_enabled
    if settings_put global private_dns_mode "$DNS_MODE"; then
        log_msg "VPN active -> Private DNS disabled (private_dns_mode=$DNS_MODE)"
        return 0
    fi
    log_msg "ERROR: failed to set private_dns_mode=$DNS_MODE (settings put rejected); will retry"
    return 1
}

# Restore the saved mode/specifier. If nothing was ever saved, do nothing so we
# never clobber a setting the user configured themselves.
restore_dns() {
    local mode specifier
    if [ ! -f "$STATE_FILE" ]; then
        log_msg "restore_dns: no saved state; nothing to restore"
        return 0
    fi
    mode=""
    specifier=""
    # shellcheck disable=SC1090
    . "$STATE_FILE"
    [ "$specifier" = null ] && specifier=""
    case "$mode" in
        off|opportunistic|hostname) ;;
        *) mode="opportunistic" ;;
    esac

    if [ "$DRY_RUN" = true ]; then
        log_msg "DRY-RUN: would restore private_dns_mode=$mode specifier=$specifier"
        return 0
    fi
    # Put the specifier back before switching the mode on: while mode=off it is
    # inert, and it must already be in place when the mode becomes hostname.
    if [ "$mode" = "hostname" ] && [ -n "$specifier" ]; then
        settings_put global private_dns_specifier "$specifier"
    fi
    if ! settings_put global private_dns_mode "$mode"; then
        log_msg "ERROR: failed to restore private_dns_mode=$mode (settings put rejected); will retry"
        return 1
    fi
    log_msg "VPN inactive -> Private DNS restored (mode=$mode specifier=$specifier)"
    return 0
}

# A short-lived lock keeps the event, safety and interface loops from mutating
# the flag/state and settings at the same time. If it cannot be taken quickly,
# the caller skips this pass: every path is idempotent and will run again.
acquire_reconcile_lock() {
    local n=0
    while [ "$n" -lt 5 ]; do
        if mkdir "$RECONCILE_LOCK_DIR" 2>/dev/null; then
            pid_write "$RECONCILE_LOCK_DIR/pid" "$$"
            return 0
        fi
        if pid_file_alive "$RECONCILE_LOCK_DIR/pid"; then
            "$SLEEP_BIN" 1
        elif [ -n "$(pid_file_pid "$RECONCILE_LOCK_DIR/pid")" ]; then
            rm -rf "$RECONCILE_LOCK_DIR"
        elif [ "$n" -ge 2 ]; then
            # Owner created the directory but never wrote its pid.
            rm -rf "$RECONCILE_LOCK_DIR"
        else
            "$SLEEP_BIN" 1
        fi
        n=$((n + 1))
    done
    return 1
}

release_reconcile_lock() {
    rm -rf "$RECONCILE_LOCK_DIR"
}

# Bring Private DNS in line with the *actual* VPN state. Idempotent: a presence
# flag records whether this module currently holds the setting disabled, so a
# missed or duplicated event can never double-toggle. Callers pass a short label
# for the log ("startup", "event", "poll") and optionally a probe mode.
reconcile() {
    local why="$1" force="$2" probe="$3"
    if ! acquire_reconcile_lock; then
        log_msg "reconcile($why): busy; skipping this pass"
        return 0
    fi
    _reconcile_locked "$why" "$force" "$probe"
    local rc=$?
    release_reconcile_lock
    return $rc
}

_reconcile_locked() {
    local why="$1" force="$2" probe="$3" up=0
    date +%s > "$HEARTBEAT_FILE" 2>/dev/null
    # A forced direction comes from a log event, which is authoritative and lets
    # us skip the live probe entirely. Timer paths pass no force; they may ask for
    # a cheap interface-only probe, but fall back to the full probe whenever we
    # are holding Private DNS off (a dumpsys-only VPN must still be seen).
    if [ -z "$force" ] && { [ -f "$FLAG_FILE" ] || state_is_managed; }; then
        probe=full
    fi
    if [ "$force" = up ]; then
        up=1
    elif [ -z "$force" ]; then
        if [ "$probe" = fast ]; then
            if vpn_active fast; then up=1; fi
        else
            if is_vpn_active; then up=1; fi
        fi
    fi
    if [ "$up" = 1 ]; then
        # The flag means "this module is currently holding Private DNS off". Do
        # not trust it blindly: the user or the ROM can re-enable Private DNS
        # while the VPN stays up (that is exactly the "still doesn't turn off"
        # report), and a stale flag from an older version would then make every
        # automatic check a no-op. Re-assert whenever the live mode is not the
        # one we set.
        if [ -f "$FLAG_FILE" ]; then
            [ "$(settings_get global private_dns_mode)" = "$DNS_MODE" ] && return 0
            log_msg "Private DNS changed externally while VPN up ($1); re-asserting"
        else
            log_msg "VPN detected ($1; $LAST_TRANSPORTS)"
        fi
        # Only record the flag once the write actually took effect. Otherwise the
        # next safety poll retries instead of believing the job is done.
        if disable_dns; then
            if [ "$DRY_RUN" != true ]; then
                : > "$FLAG_FILE"
                state_mark_managed
            fi
        fi
    else
        # Restore when either signal says we are holding the setting off: the flag
        # file (fast path) or the durable state marker (survives a lost flag).
        [ -f "$FLAG_FILE" ] || state_is_managed || return 0
        # A timer path only has this one read, so guard against a flaky "no VPN"
        # flipping Private DNS back on while the tunnel is really still up: confirm
        # once more before restoring. A forced direction came from the log and has
        # already been delayed by SETTLE in reconcile_event, so it restores as-is.
        if [ -z "$force" ]; then
            "$SLEEP_BIN" 1
            if [ "$probe" = fast ]; then
                vpn_active fast && up=1
            else
                is_vpn_active && up=1
            fi
            if [ "$up" = 1 ]; then
                log_msg "VPN still active on recheck ($why; $LAST_TRANSPORTS); keeping Private DNS off"
                return 0
            fi
        fi
        log_msg "VPN gone ($why; $LAST_TRANSPORTS)"
        if restore_dns && [ "$DRY_RUN" != true ]; then
            rm -f "$FLAG_FILE"
            state_clear_managed
        fi
    fi
}

# Direction of a log event: "up", "down" or "" (unrelated line). AOSP's Vpn.java
# keeps LOGD=true on Android 11-15, so "setting state=..." is always printed with
# tag "Vpn"; "Established by" is the INFO line on connect.
vpn_event_dir() {
    case "$1" in
        *"state=CONNECTED"*|*"Established by"*) echo up ;;
        *"state=DISCONNECTED"*|*"state=FAILED"*) echo down ;;
        *) echo "" ;;
    esac
}

# Act on a log event. The event carries the direction, so it is authoritative and
# drives the toggle; the interface probe is only consulted for the disconnect, to
# avoid restoring before the tunnel really went away. Relying on the probe alone
# was the intermittent bug (at settle time it still showed the old state).
reconcile_event() {
    local dir="$1"

    # The log line is the trigger and is authoritative, so no `dumpsys` probe is
    # needed -- that probe is what used to make the connect take 10s+ (it ran on
    # every iteration of the settle loop). Disable happens immediately.
    #
    # The disconnect is the one case that must not fire too early: several ROMs
    # keep the tunnel interface for a moment after the log line, and restoring
    # while the tunnel is still up leaves Private DNS on under a live VPN. So wait
    # for the interface to actually disappear (a cheap check, no dumpsys), up to
    # EVENT_WAIT seconds, and restore immediately once it is gone.
    if [ "$dir" = up ]; then
        reconcile "event:up" up
        return 0
    fi

    local n=0
    while [ "$n" -lt "$EVENT_WAIT" ]; do
        vpn_active fast || break
        "$SLEEP_BIN" 1
        n=$((n + 1))
    done
    [ "$SETTLE" -gt 0 ] 2>/dev/null && "$SLEEP_BIN" "$SETTLE"
    reconcile "event:down" down
}

# Event-driven watcher: follows the "Vpn" log tag so connect/disconnect are
# handled instantly. A concurrent slow poll runs alongside it because a logcat
# stream is not always trustworthy: on Android <= 12 logcat block-buffers when
# its stdout is a pipe/FIFO (the per-message fflush only arrived in Android 13),
# so a low-traffic tag like "Vpn" can leave the stream silent for a very long
# time. The poll is the safety net; because reconcile() is idempotent, it stays
# silent while the events are doing their job.
event_loop() {
    local line lpid probe dir
    if [ ! -x "$LOGCAT_BIN" ] && ! command -v "$LOGCAT_BIN" >/dev/null 2>&1; then
        log_msg "ERROR: logcat not found; using polling"
        poll_loop
        return
    fi
    # Probe once: if logcat cannot read the Vpn tag there is no point streaming.
    if ! "$LOGCAT_BIN" -d -s Vpn >/dev/null 2>&1; then
        log_msg "ERROR: logcat unusable; using polling"
        poll_loop
        return
    fi
    # Diagnostic: how many "Vpn" lines logcat can see. Zero is fine (no VPN has
    # been used since boot), but it tells us at a glance whether the tag is
    # reachable in this context.
    probe="$("$LOGCAT_BIN" -d -s Vpn 2>/dev/null | wc -l)"
    log_msg "Event probe: logcat sees ${probe:-0} 'Vpn' line(s)"
    rm -f "$FIFO_FILE"
    "$MKFIFO_BIN" "$FIFO_FILE" 2>/dev/null || {
        log_msg "ERROR: cannot create fifo; using polling"
        poll_loop
        return
    }
    log_msg "Event mode: watching 'logcat -s Vpn' (safety poll ${POLL_INTERVAL}s, full ${POLL_FULL_INTERVAL}s, iface watch ${IFACE_WATCH}s)"

    ( safety_loop ) >/dev/null 2>&1 &
    pid_write "$SAFETY_PID_FILE" "$!"
    # Independent, cheap tunnel watch: keeps the module working even if the log
    # stream never delivers a Vpn line (block-buffered on Android <= 12, or dead).
    ( iface_loop ) >/dev/null 2>&1 &
    pid_write "$IFACE_PID_FILE" "$!"

    # Restart the stream if logcat ever exits (logd restart, toybox hiccup).
    while true; do
        "$LOGCAT_BIN" -s Vpn > "$FIFO_FILE" 2>/dev/null &
        lpid=$!
        pid_write "$LOGCAT_PID_FILE" "$lpid"
        while IFS= read -r line; do
            dir="$(vpn_event_dir "$line")"
            if [ -n "$dir" ]; then
                log_msg "Event: $line"
                reconcile_event "$dir"
            fi
        done < "$FIFO_FILE"
        kill -9 "$lpid" 2>/dev/null
        wait "$lpid" 2>/dev/null
        rm -f "$LOGCAT_PID_FILE"
        log_msg "Event stream ended; retrying in ${SUPERVISOR_INTERVAL}s"
        "$SLEEP_BIN" "$SUPERVISOR_INTERVAL"
    done
}

# Slow safety poll: reconciles state so a silent/dead event stream can never
# leave the module stuck. Logs nothing unless the state actually changes. It
# exits by itself once the watcher tears the fifo down.
safety_loop() {
    local wait ticks every probe
    # Idle polls are cheap interface scans; a full dumpsys runs only every
    # POLL_FULL_INTERVAL seconds. That keeps the module always ready without
    # paying for a slow `dumpsys connectivity` every few seconds forever.
    every=$((POLL_FULL_INTERVAL / POLL_INTERVAL))
    [ "$every" -lt 1 ] && every=1
    ticks=0
    while [ -p "$FIFO_FILE" ]; do
        # While holding Private DNS off, poll fast and fully: the restore must be
        # quick even if the log event was missed, and a dumpsys-only VPN must be
        # seen. Otherwise stay cheap.
        if [ -f "$FLAG_FILE" ] || state_is_managed; then
            wait="$POLL_INTERVAL_ACTIVE"
            probe=full
            ticks=0
        else
            wait="$POLL_INTERVAL"
            probe=fast
            ticks=$((ticks + 1))
            if [ "$ticks" -ge "$every" ]; then
                probe=full
                ticks=0
            fi
        fi
        "$SLEEP_BIN" "$wait"
        [ -p "$FIFO_FILE" ] || break
        reconcile "safety" "" "$probe"
    done
}

# Fast interface watch. This is the "always ready" guarantee for the common case:
# a VpnService always brings up a tunnel interface, so reading the interface list
# (a directory scan and /proc/net/dev -- no dumpsys, no settings call) every
# IFACE_WATCH seconds notices the tunnel within a second even when the Vpn log
# stream is silent, buffered, or dead. It acts only on the connect transition and
# forces the direction, since the visible interface already proves the VPN is up.
#
# VPNs with no recognisable interface (unusual, but real) are left to the safety
# poll, which now runs fast enough (POLL_INTERVAL) to catch them within a few
# seconds rather than the old half minute.
iface_loop() {
    while [ -p "$FIFO_FILE" ]; do
        "$SLEEP_BIN" "$IFACE_WATCH"
        [ -p "$FIFO_FILE" ] || break
        [ -f "$FLAG_FILE" ] && continue
        vpn_active fast || continue
        reconcile "iface" up
    done
}

# Plain timer watcher, used when EVENT_MODE=false. It still runs the cheap
# interface watch: a tunnel appearing should not wait for the next timer tick.
poll_loop() {
    rm -f "$FIFO_FILE"
    "$MKFIFO_BIN" "$FIFO_FILE" 2>/dev/null
    ( iface_loop ) >/dev/null 2>&1 &
    pid_write "$IFACE_PID_FILE" "$!"
    while true; do
        reconcile "poll"
        "$SLEEP_BIN" "$INTERVAL"
    done
}

# Entry point run in the background by service.sh.
watch_main() {
    save_state_if_enabled
    # Reconcile once up front: a VPN may already be up when we start. The flag is
    # deliberately not wiped first: reconcile verifies the live mode against it,
    # so even a stale flag (from a crash, a reboot, or an older version) cannot
    # stop the toggle from working.
    reconcile "startup"
    if [ "$EVENT_MODE" = true ]; then
        event_loop
    else
        poll_loop
    fi
}

# Start the watcher in the background, killing any previous instance first.
# The watcher is a plain child, which is enough when a supervisor is present (it
# will resurrect it). The supervisor itself uses the detached path below, because
# a child of service.sh does not survive Magisk reaping the service process on
# some ROMs -- which is exactly why the toggle stopped after a VPN even though the
# Action button worked.
start_watcher() {
    stop_watcher
    ( watch_main ) >/dev/null 2>&1 &
    pid_write "$PID_FILE" "$!"
    log_msg "Watcher started (pid=$(pid_file_pid "$PID_FILE"), event_mode=$EVENT_MODE)"
}

# Run the supervisor loop itself. Called by the detached daemon below (and, in
# tests, directly).
daemon_main() {
    # Single-instance guard: two daemons would both poll and fight. mkdir is
    # atomic even on /data/adb, unlike a plain [ -f ] test-then-create over NFS-ish
    # or FUSE-backed storage. A lock left by a crashed daemon is reclaimed when the
    # recorded pid is not alive. The owner writes its pid immediately, and a
    # contender gives it a moment to do so before declaring the lock stale.
    local n=0
    if ! mkdir "$SUP_LOCK_DIR" 2>/dev/null; then
        pid_file_alive "$SUP_LOCK_DIR/pid" && return 0
        while [ -z "$(pid_file_pid "$SUP_LOCK_DIR/pid")" ] && [ "$n" -lt 2 ]; do
            "$SLEEP_BIN" 1
            n=$((n + 1))
        done
        pid_file_alive "$SUP_LOCK_DIR/pid" && return 0
        rm -rf "$SUP_LOCK_DIR"
        mkdir "$SUP_LOCK_DIR" 2>/dev/null || return 0
    fi
    pid_write "$SUP_LOCK_DIR/pid" "$$"
    load_config
    pid_write "$SUP_PID_FILE" "$$"
    start_watcher
    supervise_watcher
    rm -rf "$SUP_LOCK_DIR"
}

# Launch the supervisor loop as a detached daemon and return immediately. `( cmd
# & )` reparents the command to init, and setsid detaches it from the caller's
# session/process group so Magisk or the ROM cannot reap it when the launching
# process (service.sh, or the Magisk app's shell) exits. Without the detach the
# watcher would silently die and the toggle would only work via the Action button.
start_daemon() {
    # `( ... & )`: the background job is reparented to init when this subshell
    # exits. setsid additionally detaches it from the caller's session, so the
    # Magisk app's shell or a dying service.sh cannot take it down.
    ( "$SETSID_BIN" "$SHELL_PATH" -c \
        "MODDIR='$MODDIR' LIB_DIR='$LIB_DIR' . '$LIB_DIR/common.sh'; daemon_main" \
        >/dev/null 2>&1 & )
    "$SLEEP_BIN" 1
    if ! pgrep_watcher; then
        # setsid or a detached shell is not usable here (e.g. toybox without
        # setsid): fall back to a plain backgrounded subshell.
        ( daemon_main ) >/dev/null 2>&1 &
        pid_write "$SUP_PID_FILE" "$!"
        "$SLEEP_BIN" 1
    fi
}

# True when a process with the given pid is alive and not an unreaped zombie.
pid_alive() {
    local pid="$1"
    [ -n "$pid" ] || return 1
    [ -d "/proc/$pid" ] || return 1
    [ "$(awk '{print $3}' "/proc/$pid/stat" 2>/dev/null)" = Z ] && return 1
    return 0
}

# Field 22 of /proc/<pid>/stat is the process start time. Storing it next to the
# pid protects against PID reuse: a stale pid file (for example from before a
# reboot) can no longer match, and be killed as, an unrelated process.
proc_starttime() {
    awk '{print $22}' "/proc/$1/stat" 2>/dev/null
}

pid_write() {
    local st
    st="$(proc_starttime "$2")"
    echo "${2}${st:+ $st}" > "$1" 2>/dev/null
}

pid_file_pid() {
    local pid=""
    [ -r "$1" ] && read -r pid _ < "$1"
    echo "${pid:-}"
}

pid_file_alive() {
    local pid st cur
    pid=""
    st=""
    [ -r "$1" ] && read -r pid st _ < "$1"
    pid_alive "$pid" || return 1
    if [ -n "$st" ]; then
        cur="$(proc_starttime "$pid")"
        [ -n "$cur" ] && [ "$cur" != "$st" ] && return 1
    fi
    return 0
}

# True when either the supervisor or the watcher is alive. Used to decide
# whether the daemon still needs to be (re)started.
pgrep_watcher() {
    pid_file_alive "$SUP_PID_FILE" && return 0
    pid_file_alive "$PID_FILE" && return 0
    return 1
}

# Bring the background daemon up unless it is already running. Safe to call from
# anywhere: the Action button calls it so a tap repairs a dead watcher, and thus
# also guarantees the disconnect restore keeps working afterwards.
ensure_watcher() {
    pgrep_watcher && return 0
    log_msg "ensure_watcher: no live watcher; starting daemon"
    start_daemon
}

# SIGKILL, not SIGTERM: mksh (Android's /system/bin/sh) does not terminate a
# backgrounded subshell that is looping on SIGTERM, only on SIGKILL. Without
# this a restart would leak watcher processes and uninstall would leave the
# module toggling DNS forever.
stop_watcher() {
    local pid
    if pid_file_alive "$LOGCAT_PID_FILE"; then
        pid="$(pid_file_pid "$LOGCAT_PID_FILE")"
        [ -n "$pid" ] && kill "$pid" 2>/dev/null
    fi
    rm -f "$LOGCAT_PID_FILE"
    if pid_file_alive "$SAFETY_PID_FILE"; then
        pid="$(pid_file_pid "$SAFETY_PID_FILE")"
        [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$SAFETY_PID_FILE"
    if pid_file_alive "$IFACE_PID_FILE"; then
        pid="$(pid_file_pid "$IFACE_PID_FILE")"
        [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$IFACE_PID_FILE"
    if pid_file_alive "$PID_FILE"; then
        pid="$(pid_file_pid "$PID_FILE")"
        [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$PID_FILE"
    rm -f "$FIFO_FILE" "$HEARTBEAT_FILE"
    rm -rf "$RECONCILE_LOCK_DIR"
}

# Stop the whole daemon: the supervisor loop as well as the watcher it owns.
# Used by uninstall so nothing keeps toggling DNS after the module is gone.
stop_daemon() {
    local pid
    if pid_file_alive "$SUP_PID_FILE"; then
        pid="$(pid_file_pid "$SUP_PID_FILE")"
        [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null
    fi
    rm -f "$SUP_PID_FILE"
    rm -rf "$SUP_LOCK_DIR"
    stop_watcher
}

# The watcher runs in the background and nothing in Android restarts it if it
# dies (Magisk has no cron). A supervisor stays resident instead: it restarts the
# watcher when its pid is gone and when the heartbeat is stale (a hung watcher).
# It exits once the module is marked for removal or disabled.
supervise_watcher() {
    local pid hb now stale
    while :; do
        if [ ! -d "$MODDIR" ] || [ -f "$MODDIR/remove" ] || [ -f "$MODDIR/disable" ]; then
            log_msg "Supervisor: module disabled/removed; stopping"
            # Uninstall.sh restores on removal, but a plain Magisk "disable" does
            # not run it. Restore here so disabling the module never leaves
            # Private DNS stuck off.
            if [ "$RESTORE_ON_EXIT" = true ] \
                && { [ -f "$FLAG_FILE" ] || state_is_managed; }; then
                reconcile "disable" down
                # If the lock was busy, reconcile skipped without restoring.
                # We are stopping anyway, so make one final direct attempt.
                if [ "$DRY_RUN" != true ] \
                    && { [ -f "$FLAG_FILE" ] || state_is_managed; }; then
                    restore_dns && { rm -f "$FLAG_FILE"; state_clear_managed; }
                fi
            fi
            stop_watcher
            rm -f "$SUP_PID_FILE"
            return 0
        fi
        stale=1
        if [ -f "$HEARTBEAT_FILE" ]; then
            hb="$(cat "$HEARTBEAT_FILE" 2>/dev/null)"
            now="$(date +%s)"
            case "$hb" in ''|*[!0-9]*) hb=0 ;; esac
            [ $((now - hb)) -lt "$((POLL_INTERVAL * 3 + 60))" ] && stale=0
        fi
        pid="$(pid_file_pid "$PID_FILE")"
        if ! pid_file_alive "$PID_FILE" || [ "$stale" = 1 ]; then
            log_msg "Supervisor: watcher ${pid:-absent} gone or stale; restarting"
            start_watcher
        fi
        "$SLEEP_BIN" "$SUPERVISOR_INTERVAL"
    done
}

# Everything needed to see why a device does or does not toggle. Printed by the
# Action button and written to the log at startup.
diag_dump() {
    local netdev_vpn="" dev pid
    if [ -r "$NETDEV_FILE" ]; then
        while read -r dev; do
            case "$dev" in *:*) ;; *) continue ;; esac
            dev="${dev%%:*}"; dev="${dev##* }"
            [ -n "$dev" ] || continue
            vpn_iface_name "$dev" && netdev_vpn="$netdev_vpn$dev "
        done < "$NETDEV_FILE"
    fi
    pid="$(pid_file_pid "$PID_FILE")"
    echo "settings binary : $SETTINGS_BIN [$(command -v "$SETTINGS_BIN" >/dev/null 2>&1 && echo ok || echo missing)]"
    echo "private_dns_mode: $(settings_get global private_dns_mode)"
    echo "specifier       : $(settings_get global private_dns_specifier)"
    echo "supervisor      : $([ -f "$SUP_PID_FILE" ] && pid_file_pid "$SUP_PID_FILE" || echo none) $(pid_file_alive "$SUP_PID_FILE" && echo alive || echo dead)"
    echo "watcher         : ${pid:-none} $(pid_file_alive "$PID_FILE" && echo alive || echo dead)"
    echo "iface watch     : $([ -f "$IFACE_PID_FILE" ] && pid_file_pid "$IFACE_PID_FILE" || echo none) $(pid_file_alive "$IFACE_PID_FILE" && echo alive || echo dead)"
    echo "state flag      : $([ -f "$FLAG_FILE" ] && echo set || echo unset)"
    if [ -f "$HEARTBEAT_FILE" ]; then
        echo "heartbeat       : $(cat "$HEARTBEAT_FILE" 2>/dev/null) (now $(date +%s))"
    fi
    echo "sysfs net       : $(ls "$SYSFS_NET" 2>/dev/null | tr '\n' ' ')"
    echo "netdev vpn iface: ${netdev_vpn:-none}"
    echo "dumpsys VPN     : $(run_dumpsys \
        | grep -E 'Transports:|NetworkAgentInfo \[VPN|type: VPN' | head -n 8 | tr '\n' '|')"
}

log_diag() {
    [ "$LOG" = true ] || return 0
    { echo "$(date '+%Y-%m-%d %H:%M:%S') --- diagnostics ---"; diag_dump; } >> "$LOG_FILE"
}

# One-shot check used by action.sh (button in the Magisk app). Prints enough
# detail to diagnose why nothing changes on a given device.
run_once() {
    diag_dump
    # A tap repairs the background watcher, so future connect/disconnect cycles are
    # handled automatically even after the watcher died for any reason.
    ensure_watcher
    if ! acquire_reconcile_lock; then
        echo "Action: busy (another reconcile is running); try again"
        return 1
    fi
    if is_vpn_active; then
        echo "VPN: ACTIVE (${LAST_TRANSPORTS})"
        if disable_dns; then
            if [ "$DRY_RUN" != true ]; then
                : > "$FLAG_FILE"
                state_mark_managed
            fi
            echo "Action: private_dns_mode -> $(settings_get global private_dns_mode)"
        else
            echo "Action: FAILED to change Private DNS (see $LOG_FILE)"
        fi
    else
        echo "VPN: INACTIVE (${LAST_TRANSPORTS})"
        if restore_dns && [ "$DRY_RUN" != true ]; then
            rm -f "$FLAG_FILE"
            state_clear_managed
        fi
        echo "Action: private_dns_mode = $(settings_get global private_dns_mode)"
    fi
    release_reconcile_lock
}
