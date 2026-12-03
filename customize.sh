#!/system/bin/sh
# Magisk installer hook. Sets permissions and migrates config from an old install.
# NOTE: do NOT set SKIPUNZIP here — Magisk only extracts the module files when it
# is unset (it extracts customize.sh alone, then the rest of the zip). With
# SKIPUNZIP=1 service.sh/common.sh/module.prop would never be installed.

CONF_FILE="${CONF_FILE:-/data/adb/private_dns_auto_toggle.conf}"

if [ -f "$CONF_FILE" ]; then
    ui_print "- Keeping existing config: $CONF_FILE"
    rm -f "$MODPATH/private_dns_auto_toggle.conf"
    # Add keys introduced by later releases so they are visible and tunable.
    # Defaults also live in common.sh, which is what actually applies if a key is
    # missing; this only makes upgrades self-documenting.
    if ! grep -q '^EVENT_MODE=' "$CONF_FILE"; then
        {
            echo ""
            echo "# Added in v1.1.1"
            echo "# Toggle on VPN events from the system log instead of polling (true/false)."
            echo "EVENT_MODE=true"
            echo "# Safety-net poll interval in seconds (runs alongside the event stream)."
            echo "POLL_INTERVAL=5"
        } >> "$CONF_FILE"
        ui_print "- Config migrated: EVENT_MODE / POLL_INTERVAL added"
    fi
    if ! grep -q '^POLL_INTERVAL_ACTIVE=' "$CONF_FILE"; then
        {
            echo ""
            echo "# Added in v1.1.3"
            echo "# Fast safety-net interval while a VPN is active (seconds)."
            echo "POLL_INTERVAL_ACTIVE=3"
            echo "# Seconds to wait for the live probe to confirm a log event."
            echo "EVENT_WAIT=3"
            echo "# Delay before restoring Private DNS after the tunnel disappears."
            echo "SETTLE=1"
        } >> "$CONF_FILE"
        ui_print "- Config migrated: POLL_INTERVAL_ACTIVE / EVENT_WAIT / SETTLE added"
    fi
    if ! grep -q '^IFACE_WATCH=' "$CONF_FILE"; then
        {
            echo ""
            echo "# Added in v1.1.11"
            echo "# Interface-watch interval in seconds: a tiny loop (no dumpsys) that"
            echo "# notices a tunnel appearing even if the Vpn log stream is silent or dead."
            echo "IFACE_WATCH=1"
        } >> "$CONF_FILE"
        ui_print "- Config migrated: IFACE_WATCH added"
    fi
    if ! grep -q '^POLL_FULL_INTERVAL=' "$CONF_FILE"; then
        {
            echo ""
            echo "# Added in v1.2.0"
            echo "# Idle cadence (seconds) for the full dumpsys probe. Cheap interface"
            echo "# scans still run every POLL_INTERVAL; this only throttles dumpsys."
            echo "POLL_FULL_INTERVAL=10"
        } >> "$CONF_FILE"
        ui_print "- Config migrated: POLL_FULL_INTERVAL added"
    fi
    if ! grep -q '^DUMPSYS_TIMEOUT=' "$CONF_FILE"; then
        {
            echo "# Maximum seconds to wait for dumpsys (0 = no timeout)."
            echo "DUMPSYS_TIMEOUT=5"
        } >> "$CONF_FILE"
    fi
    if ! grep -q '^LOG_MAX_BYTES=' "$CONF_FILE"; then
        {
            echo "# Rotate the log once it grows past this many bytes (0 = never)."
            echo "LOG_MAX_BYTES=262144"
        } >> "$CONF_FILE"
    fi
    # The safety poll used to be a slow 30s. Lower that known default so the
    # update actually takes effect without a reinstall.
    if grep -q '^POLL_INTERVAL=30$' "$CONF_FILE"; then
        sed -i 's/^POLL_INTERVAL=30$/POLL_INTERVAL=5/' "$CONF_FILE"
        ui_print "- Config migrated: POLL_INTERVAL 30 -> 5 (faster catch)"
    fi
    # Latency knobs changed across releases. Move a config over only when it still
    # holds a known release's defaults, so a hand-tuned value is never overwritten.
    #   v1.1.7 defaults: SETTLE=1 EVENT_WAIT=4 POLL_INTERVAL_ACTIVE=5
    #   v1.1.8 defaults: SETTLE=0 EVENT_WAIT=3 POLL_INTERVAL_ACTIVE=3
    #   v1.1.9 defaults: SETTLE=1 EVENT_WAIT=3 POLL_INTERVAL_ACTIVE=3
    if grep -q '^EVENT_WAIT=4$' "$CONF_FILE" \
        && grep -q '^POLL_INTERVAL_ACTIVE=5$' "$CONF_FILE"; then
        sed -i 's/^EVENT_WAIT=4$/EVENT_WAIT=3/; s/^POLL_INTERVAL_ACTIVE=5$/POLL_INTERVAL_ACTIVE=3/' \
            "$CONF_FILE"
        ui_print "- Config migrated: latency defaults updated"
    fi
    if grep -q '^SETTLE=0$' "$CONF_FILE"; then
        sed -i 's/^SETTLE=0$/SETTLE=1/' "$CONF_FILE"
        ui_print "- Config migrated: restore delay set to 1s (disable stays instant)"
    fi
fi

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm "$MODPATH/common.sh" 0 0 0644

ui_print "- Private DNS Auto Toggle installed"
ui_print "- Config: /data/adb/private_dns_auto_toggle.conf"
ui_print "- Action button in the Magisk app runs a one-shot toggle"
