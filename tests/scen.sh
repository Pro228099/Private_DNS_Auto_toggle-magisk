#!/bin/sh
# Usage: <sh|mksh|dash> scen.sh <scenario-number> <root-dir>
# Each run is a fresh process with its own root, so no cross-scenario leakage.
HERE=$(cd "$(dirname "$0")" && pwd)
MOD=${MOD:-$(cd "$HERE/.." && pwd)}
N=$1; ROOT=$2; BIN=$ROOT/bin
mkdir -p "$ROOT/settings" "$ROOT/net" "$BIN" "$ROOT/mod"
# Detached-daemon support: a real shell + setsid for start_daemon, and a per-run
# supervisor pid file.
export SHELL_PATH=${SHELL_PATH:-/bin/sh}
export SETSID_BIN=${SETSID_BIN:-/usr/bin/setsid}

cat > "$BIN/settings" <<'EOF'
#!/bin/sh
d="${SETTINGS_DIR:?}"
[ -f "$d/FROZEN" ] && exit 1            # simulate a write that never sticks
case "$1" in
  get) cat "$d/$2.$3" 2>/dev/null ;;
  put) printf '%s' "$4" > "$d/$2.$3" ;;
esac
EOF
cat > "$BIN/dumpsys" <<'EOF'
#!/bin/sh
# Android 12+ layout: underlying network block first, VPN in its own block. The
# active default network stays WIFI/CELL, so a parser that reads only the FIRST
# Transports line misses the tunnel.
if [ -n "$DUMPSYS_SEQ" ] && [ -f "$DUMPSYS_SEQ" ]; then
  t=$(sed -n '1p' "$DUMPSYS_SEQ")
  tail -n +2 "$DUMPSYS_SEQ" > "$DUMPSYS_SEQ.tmp" 2>/dev/null
  mv "$DUMPSYS_SEQ.tmp" "$DUMPSYS_SEQ" 2>/dev/null
else
  t=$(cat "${PROBE_FILE:-$TRANSPORT_FILE}" 2>/dev/null)
fi
base=${t%%&*}
printf 'Current Networks:\n'
printf '  NetworkAgentInfo [%s () - 100] {\n    Transports: %s\n    Capabilities: NOT_RESTRICTED&TRUSTED&NOT_VPN&VALIDATED\n  }\n' "$base" "$base"
case "$t" in
  *VPN*)
    printf '  NetworkAgentInfo [VPN () - 101] {\n    Transports: VPN\n    Capabilities: NOT_RESTRICTED&TRUSTED&NOT_VPN&VALIDATED\n  }\n'
    printf 'Active default network: 101\n'
    ;;
  *) printf 'Active default network: 100\n' ;;
esac
EOF
cat > "$BIN/logcat" <<'EOF'
#!/bin/sh
for a in "$@"; do [ "$a" = "-d" ] && { cat "$FEED_FILE" 2>/dev/null; exit 0; }; done
tail -n +1 -f "$FEED_FILE"
EOF
cat > "$BIN/logcat_buffered" <<'EOF'
#!/bin/sh
for a in "$@"; do [ "$a" = "-d" ] && { cat "$FEED_FILE" 2>/dev/null; exit 0; }; done
buf=""
while IFS= read -r line; do
  buf="$buf$line
"
  [ "${#buf}" -ge 4096 ] && { printf '%s' "$buf"; buf=""; }
done < "$FEED_FILE"
EOF
cat > "$BIN/logcat_exit" <<'EOF'
#!/bin/sh
for a in "$@"; do [ "$a" = "-d" ] && { echo probe; exit 0; }; done
exit 0
EOF
# A slow dumpsys, as on a real device: each call costs seconds and is recorded so
# a test can assert whether the toggle path paid for it at all.
cat > "$BIN/dumpsys_slow" <<'EOF'
#!/bin/sh
[ -n "$DUMPSYS_MARK" ] && echo x >> "$DUMPSYS_MARK"
/bin/sleep "${DUMPSYS_DELAY:-3}"
if [ -n "$DUMPSYS_SEQ" ] && [ -f "$DUMPSYS_SEQ" ]; then
  t=$(sed -n '1p' "$DUMPSYS_SEQ")
else
  t=$(cat "${PROBE_FILE:-$TRANSPORT_FILE}" 2>/dev/null)
fi
printf 'Current Networks:\n'
case "$t" in
  *VPN*) printf '  NetworkAgentInfo [VPN () - 101] {\n    Transports: VPN\n  }\n' ;;
  *)     printf '  NetworkAgentInfo [WIFI () - 100] {\n    Transports: WIFI\n  }\n' ;;
esac
EOF
chmod +x "$BIN"/*

: > "$ROOT/netdev"
: > "$ROOT/feed"; echo "WIFI" > "$ROOT/transport"; echo "WIFI" > "$ROOT/probe"
echo "hostname" > "$ROOT/settings/global.private_dns_mode"
echo "xbox-dns.ru" > "$ROOT/settings/global.private_dns_specifier"

if [ "$N" = 6 ]; then
  printf 'EVENT_MODE=false\nINTERVAL=1\nPOLL_INTERVAL=2\nSETTLE=0\nLOG=true\n' > "$ROOT/conf"
elif [ "$N" = 8 ] || [ "$N" = 9 ]; then
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=60\nPOLL_INTERVAL_ACTIVE=60\nSETTLE=1\nEVENT_WAIT=3\nLOG=true\n' > "$ROOT/conf"
elif [ "$N" = 10 ] || [ "$N" = 11 ]; then
  printf 'EVENT_MODE=false\nINTERVAL=1\nPOLL_INTERVAL=1\nLOG=true\n' > "$ROOT/conf"
elif [ "$N" = 12 ]; then
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=2\nSETTLE=0\nLOG=true\n' > "$ROOT/conf"
elif [ "$N" = 13 ]; then
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=1\nPOLL_INTERVAL_ACTIVE=1\nPOLL_FULL_INTERVAL=1\nSUPERVISOR_INTERVAL=1\nSETTLE=0\nLOG=true\n' > "$ROOT/conf"
elif [ "$N" = 24 ]; then
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=1\nPOLL_INTERVAL_ACTIVE=1\nSUPERVISOR_INTERVAL=1\nIFACE_WATCH=1\nSETTLE=0\nLOG=true\n' > "$ROOT/conf"
elif [ "$N" = 25 ]; then
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=1\nPOLL_INTERVAL_ACTIVE=1\nSETTLE=0\nLOG=true\nDRY_RUN=true\n' > "$ROOT/conf"
elif [ "$N" = 26 ]; then
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=1\nPOLL_INTERVAL_ACTIVE=1\nPOLL_FULL_INTERVAL=8\nIFACE_WATCH=1\nSETTLE=0\nLOG=true\n' > "$ROOT/conf"
elif [ "$N" = 27 ]; then
  printf 'LOG=true\nLOG_MAX_BYTES=200\n' > "$ROOT/conf"
else
  case "$N" in
    1|4|5|7) POLL=15 ;;
    *)       POLL=2 ;;
  esac
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=%s\nPOLL_INTERVAL_ACTIVE=%s\nSETTLE=0\nLOG=true\n' "$POLL" "$POLL" > "$ROOT/conf"
fi

# PROBE_FILE is what dumpsys reports; defaults to TRANSPORT_FILE. Scenarios 8/9
# point it at a separate file to simulate the ~1s window where the log event has
# fired but the tunnel interface hasn't moved yet.
export SETTINGS_DIR=$ROOT/settings TRANSPORT_FILE=$ROOT/transport PROBE_FILE=$ROOT/transport FEED_FILE=$ROOT/feed
export SETTINGS_BIN=$BIN/settings DUMPSYS_BIN=$BIN/dumpsys LOGCAT_BIN=$BIN/logcat
export SLEEP_BIN=/bin/sleep MKFIFO_BIN=/usr/bin/mkfifo SYSFS_NET=$ROOT/net NETDEV_FILE=$ROOT/netdev
export DUMPSYS_SEQ=$ROOT/seq
export CONF_FILE=$ROOT/conf STATE_FILE=$ROOT/state FLAG_FILE=$ROOT/vpn.flag
export PID_FILE=$ROOT/pid SUP_PID_FILE=$ROOT/sup.pid SUP_LOCK_DIR=$ROOT/sup.lock RECONCILE_LOCK_DIR=$ROOT/reconcile.lock LOGCAT_PID_FILE=$ROOT/logcat.pid SAFETY_PID_FILE=$ROOT/safety.pid IFACE_PID_FILE=$ROOT/iface.pid
export FIFO_FILE=$ROOT/fifo LOG_FILE=$ROOT/log HEARTBEAT_FILE=$ROOT/heartbeat
export LOG_MAX_BYTES=262144 DUMPSYS_TIMEOUT=5
export MODDIR=$ROOT/mod
# The daemon re-sources common.sh from LIB_DIR; in tests that is the real module
# dir, while MODDIR is the (throwaway) directory the supervisor watches.
export LIB_DIR=$MOD

. "$MOD/common.sh"
load_config

PASS=0; FAIL=0
ok(){ echo "  PASS: $1"; PASS=$((PASS+1)); }
no(){ echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
wait_for(){ n=0; while [ "$n" -lt "$2" ]; do grep -q "$1" "$LOG_FILE" 2>/dev/null && return 0; /bin/sleep 0.2; n=$((n+1)); done; return 1; }
alive(){ [ -n "$1" ] && [ -d "/proc/$1" ] && [ "$(awk '{print $3}' /proc/$1/stat 2>/dev/null)" != Z ]; }
pidf(){ pid=""; [ -r "$1" ] && read -r pid _ < "$1"; echo "${pid:-}"; }

case "$N" in
1)
  export LOGCAT_BIN=$BIN/logcat
  start_watcher; /bin/sleep 1
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  echo "10-08 00:00:01.0  1  1 I Vpn     : setting state=CONNECTED, reason=establish" >> "$FEED_FILE"
  wait_for "VPN detected (event" 30 && ok "event connect handled instantly" || { no "event connect"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off" || no "mode should be off"
  echo "WIFI" > "$TRANSPORT_FILE"
  echo "10-08 00:00:05.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "event disconnect handled" || { no "event disconnect"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored" || no "mode should be hostname"
  [ "$(grep -c 'VPN detected' "$LOG_FILE")" = 1 ] && ok "no double-toggle (detected once)" || no "double detected"
  [ "$(grep -c 'VPN gone' "$LOG_FILE")" = 1 ] && ok "no double-toggle (gone once)" || no "double gone"
  stop_watcher
  ;;
2)
  export LOGCAT_BIN=$BIN/logcat_buffered
  start_watcher; /bin/sleep 1
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  echo "10-08 00:00:01.0  1  1 I Vpn     : setting state=CONNECTED, reason=establish" >> "$FEED_FILE"
  wait_for "VPN active -> Private DNS disabled" 120 && ok "safety poll disabled DNS" || { no "safety poll"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off via safety" || no "mode should be off"
  echo "WIFI" > "$TRANSPORT_FILE"
  wait_for "VPN inactive -> Private DNS restored" 120 && ok "safety poll restored DNS" || { no "safety restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored via safety" || no "mode should be hostname"
  stop_watcher
  ;;
3)
  export LOGCAT_BIN=$BIN/logcat_exit
  start_watcher; /bin/sleep 1
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  wait_for "VPN active -> Private DNS disabled" 120 && ok "safety poll covers dead stream" || { no "dead stream"; cat "$LOG_FILE"; }
  wait_for "Event stream ended" 20 && ok "dead stream detected" || no "no stream-ended log"
  stop_watcher
  ;;
4)
  export LOGCAT_BIN=$BIN/logcat
  start_watcher; /bin/sleep 1
  wp=$(pidf "$PID_FILE"); lp=$(pidf "$LOGCAT_PID_FILE"); sp=$(pidf "$SAFETY_PID_FILE")
  stop_watcher; /bin/sleep 1
  alive "$wp" && no "watcher still alive" || ok "watcher killed"
  alive "$lp" && no "logcat still alive" || ok "logcat killed"
  alive "$sp" && no "safety still alive" || ok "safety killed"
  [ -e "$PID_FILE" ] && no "pid file left" || ok "pid file removed"
  [ -e "$FIFO_FILE" ] && no "fifo left" || ok "fifo removed"
  ;;
5)
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  : > "$FLAG_FILE"
  start_watcher; /bin/sleep 2
  # Either wording is fine: a fresh detection or a re-assert over a stale flag.
  wait_for "(startup" 30 && ok "startup reconcile detected VPN" || { no "startup reconcile"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off after reboot with VPN" || no "mode should be off"
  stop_watcher
  ;;
6)
  export LOGCAT_BIN=$BIN/logcat
  start_watcher; /bin/sleep 1
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  wait_for "VPN detected (poll" 30 && ok "poll mode detected VPN" || { no "poll detect"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "poll mode disabled DNS" || no "mode should be off"
  echo "WIFI" > "$TRANSPORT_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "poll mode restored DNS" || { no "poll restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "poll mode mode restored" || no "mode should be hostname"
  stop_watcher
  ;;
7)
  export LOGCAT_BIN=$BIN/logcat
  : > "$SETTINGS_DIR/FROZEN"
  start_watcher; /bin/sleep 1
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  echo "10-08 00:00:01.0  1  1 I Vpn     : setting state=CONNECTED, reason=establish" >> "$FEED_FILE"
  wait_for "ERROR: failed to set private_dns_mode" 30 && ok "logs write failure" || { no "no failure log"; cat "$LOG_FILE"; }
  [ -f "$FLAG_FILE" ] && no "flag set despite failure" || ok "flag not set on failure"
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode untouched on failure" || no "mode changed unexpectedly"
  stop_watcher
  ;;
8)
  # CONNECT race: the log line fires while the live probe still reports no tunnel.
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI" > "$TRANSPORT_FILE"; echo "WIFI" > "$PROBE_FILE"
  start_watcher; /bin/sleep 1
  echo "10-08 00:00:01.0  1  1 I Vpn     : setting state=CONNECTED, reason=establish" >> "$FEED_FILE"
  /bin/sleep 2
  echo "WIFI&VPN" > "$PROBE_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "connect survived the race" || { no "connect race"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off after connect race" || no "mode should be off"
  stop_watcher
  ;;
9)
  # DISCONNECT race: the log line fires while the probe still reports the tunnel up.
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI&VPN" > "$TRANSPORT_FILE"; echo "WIFI&VPN" > "$PROBE_FILE"
  start_watcher; /bin/sleep 1
  wait_for "VPN active -> Private DNS disabled" 30 && ok "precondition: DNS disabled" || { no "precondition"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] || no "precondition mode off"
  echo "10-08 00:00:09.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  /bin/sleep 2
  echo "WIFI" > "$PROBE_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "disconnect survived the race" || { no "disconnect race"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored after disconnect race" || no "mode should be hostname"
  [ ! -f "$FLAG_FILE" ] && ok "flag cleared after restore" || no "flag should be cleared"
  stop_watcher
  ;;
10)
  # Detection must also work when only /proc/net/dev shows the tunnel (sysfs
  # restricted, dumpsys not showing VPN). This is the "still doesn't turn off"
  # class of failure on ROMs where dumpsys looks different.
  export LOGCAT_BIN=$BIN/logcat
  printf 'Inter-|   Receive                                                |  Transmit\n face |bytes    packets errs drop fifo frame compressed multicast|bytes\n    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  wait_for "netdev tun0" 30 && ok "detected VPN via /proc/net/dev" || { no "netdev detect"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off via netdev" || no "mode should be off"
  stop_watcher
  ;;
11)
  # Anti-flap: one spurious "no VPN" read while the tunnel is still up must not
  # restore Private DNS. dumpsys sequence: VPN (sets off), then the safety poll's
  # two reads = "no VPN", "VPN" -> the recheck keeps it off.
  export LOGCAT_BIN=$BIN/logcat
  printf 'WIFI&VPN\nWIFI\nWIFI&VPN\n' > "$DUMPSYS_SEQ"
  start_watcher; /bin/sleep 1
  wait_for "VPN detected" 30 && ok "flag set on first (real) VPN read" || { no "initial detect"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off initially" || no "mode should be off"
  wait_for "still active on recheck" 30 && ok "flaky no-VPN read was rejected" || { no "no recheck"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode stayed off through the flap" || no "mode should stay off"
  [ -f "$FLAG_FILE" ] && ok "flag kept while VPN really up" || no "flag should be kept"
  stop_watcher
  ;;
12)
  # The reported bug: a stale flag (left over from an older version, or set while
  # the user had DNS off) makes every automatic check a no-op even though Private
  # DNS is actually ON. reconcile must re-assert instead of trusting the flag.
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  : > "$FLAG_FILE"                     # stale flag, but mode is hostname (on)
  start_watcher; /bin/sleep 1
  wait_for "changed externally while VPN up" 30 && ok "stale flag detected" || { no "stale flag not detected"; cat "$LOG_FILE"; }
  wait_for "VPN active -> Private DNS disabled" 30 && ok "re-asserted DNS off" || { no "not re-asserted"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off despite stale flag" || no "mode should be off"
  stop_watcher
  ;;
13)
  # Supervisor: if the watcher dies, the resident supervisor brings it back, so
  # the toggle keeps working without a reboot.
  export LOGCAT_BIN=$BIN/logcat
  ( supervise_watcher ) >/dev/null 2>&1 &
  sup=$!
  /bin/sleep 1
  first=$(pidf "$PID_FILE")
  [ -n "$first" ] && ok "supervisor started a watcher" || no "no watcher started"
  kill -9 "$first" 2>/dev/null
  /bin/sleep 4
  second=$(pidf "$PID_FILE")
  [ -n "$second" ] && [ "$second" != "$first" ] && ok "supervisor restarted the dead watcher" || no "watcher not restarted (was $first now $second)"
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "toggle works after restart" || { no "toggle after restart"; cat "$LOG_FILE"; }
  kill -9 "$sup" 2>/dev/null
  stop_watcher
  ;;
14)
  # Real-interface detection, as on the reporting device: the tunnel shows up as
  # tun0 in /proc/net/dev and dumpsys never lists a VPN network. Connect must
  # disable Private DNS and disconnect must restore mode AND specifier.
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  printf 'Inter-|   Receive                                                |  Transmit\n face |bytes    packets errs drop fifo frame compressed multicast|bytes\n    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  echo "10-08 00:00:01.0  1  1 I Vpn     : setting state=CONNECTED, reason=establish" >> "$FEED_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "iface connect disabled DNS" || { no "iface connect"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off after iface connect" || no "mode should be off"
  : > "$NETDEV_FILE"
  echo "10-08 00:00:09.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "iface disconnect restored DNS" || { no "iface restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored after iface disconnect" || no "mode should be hostname"
  [ "$(cat "$SETTINGS_DIR/global.private_dns_specifier")" = xbox-dns.ru ] && ok "specifier restored" || no "specifier should be restored"
  [ ! -f "$FLAG_FILE" ] && ok "flag cleared after iface restore" || no "flag should be cleared"
  stop_watcher
  ;;
15)
  # Same interface-based connect/disconnect, but the log stream is dead, so only
  # the safety poll can restore. The restore must not depend on the event stream.
  export LOGCAT_BIN=$BIN/logcat_exit
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "safety disabled on iface up" || { no "safety disable"; cat "$LOG_FILE"; }
  : > "$NETDEV_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "safety restored on iface down" || { no "safety restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored via safety" || no "mode should be hostname"
  stop_watcher
  ;;
16)
  # The flag file is not durable: it is wiped on every watcher restart and can be
  # lost to a crash. The managed marker in the state file must still drive the
  # restore, otherwise Private DNS would stay off after the VPN goes away.
  export LOGCAT_BIN=$BIN/logcat_exit
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "disabled on iface up" || { no "no disable"; cat "$LOG_FILE"; }
  grep -q '^managed=1' "$STATE_FILE" && ok "state marked managed" || no "state should be marked managed"
  rm -f "$FLAG_FILE"                    # flag lost (restart/crash)
  : > "$NETDEV_FILE"
  wait_for "VPN inactive -> Private DNS restored" 60 && ok "restored via durable marker" || { no "no restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored without flag" || no "mode should be hostname"
  grep -q '^managed=1' "$STATE_FILE" && no "marker should be cleared" || ok "marker cleared after restore"
  stop_watcher
  ;;
17)
  # The launcher (service.sh) starts the supervisor as a detached daemon and
  # returns. The daemon must keep the watcher alive and handle a full
  # connect/disconnect cycle, including the restore -- the reported failure was
  # that nothing was running after the launcher exited.
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI" > "$TRANSPORT_FILE"
  start_daemon
  pgrep_watcher && ok "daemon is running after start_daemon" || no "no daemon after start_daemon"
  [ -n "$(pidf "$SUP_PID_FILE")" ] && ok "supervisor pid recorded" || no "no supervisor pid"
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "daemon disabled on VPN up" || { no "daemon no disable"; cat "$LOG_FILE"; }
  : > "$NETDEV_FILE"
  wait_for "VPN inactive -> Private DNS restored" 60 && ok "daemon restored on VPN down" || { no "daemon no restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored by daemon" || no "mode should be hostname"
  stop_daemon
  ;;
18)
  # A tap on Action must repair a dead daemon, so the automatic toggle (and the
  # restore) works again without a reboot.
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI" > "$TRANSPORT_FILE"
  start_daemon
  sup=$(pidf "$SUP_PID_FILE")
  wat=$(pidf "$PID_FILE")
  kill -9 "$sup" "$wat" 2>/dev/null
  /bin/sleep 1
  ensure_watcher
  pgrep_watcher && ok "ensure_watcher revived the daemon" || no "daemon not revived"
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "revived daemon disables" || { no "revived no disable"; cat "$LOG_FILE"; }
  : > "$NETDEV_FILE"
  wait_for "VPN inactive -> Private DNS restored" 60 && ok "revived daemon restores" || { no "revived no restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored after revival" || no "mode should be hostname"
  stop_daemon
  ;;
19)
  # Two daemons must never run at once: they would both poll and fight. Starting
  # twice must leave a single watcher/supervisor.
  export LOGCAT_BIN=$BIN/logcat_exit
  echo "WIFI" > "$TRANSPORT_FILE"
  start_daemon
  w1=$(pidf "$PID_FILE")
  start_daemon
  w2=$(pidf "$PID_FILE")
  [ -n "$w1" ] && [ "$w1" = "$w2" ] && ok "second start_daemon kept the same watcher" || no "duplicate daemon ($w1 -> $w2)"
  lockpid=$(pidf "$SUP_LOCK_DIR/pid")
  pid_alive "$lockpid" && ok "single supervisor holds the lock" || no "lock owner not alive ($lockpid)"
  [ "$(pidf "$SUP_LOCK_DIR/pid")" = "$lockpid" ] && ok "lock owner unchanged after second start" || no "lock owner changed"
  stop_daemon
  ;;
20)
  # The reporting device's `dumpsys` is slow (seconds). Disable must not call it:
  # the connect path is event-driven and asserts off immediately, so the toggle is
  # instant regardless of how slow the probe is. Restore still happens.
  export LOGCAT_BIN=$BIN/logcat
  export DUMPSYS_BIN=$BIN/dumpsys_slow DUMPSYS_DELAY=3 DUMPSYS_MARK=$ROOT/dumpsys.calls
  : > "$DUMPSYS_MARK"
  echo "WIFI" > "$TRANSPORT_FILE"
  # Let the one-off startup reconcile finish its slow dumpsys so we time only the
  # event handling itself.
  start_watcher; /bin/sleep 5
  # The tunnel appears as tun0 (the cheap interface probe sees it; no dumpsys is
  # needed on the event path). Assert on latency: the event must not wait for a
  # slow dumpsys.
  printf 'Inter-|   Receive\n face |bytes\n    lo: 1 1 0 0 0 0 0 0\n  tun0: 2 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  t0=$(date +%s)
  echo "10-08 00:00:01.0  1  1 I Vpn     : setting state=CONNECTED, reason=establish" >> "$FEED_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "slow-dumpsys connect disabled" || { no "connect with slow dumpsys"; cat "$LOG_FILE"; }
  dt=$(( $(date +%s) - t0 ))
  [ "$dt" -le 1 ] && ok "disable was instant (${dt}s despite a ${DUMPSYS_DELAY}s dumpsys)" || no "disable took ${dt}s"
  # Disconnect restores (tunnel really gone), and dumpsys is not consulted there either.
  : > "$NETDEV_FILE"
  echo "10-08 00:00:09.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "slow-dumpsys disconnect restored" || { no "restore with slow dumpsys"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored" || no "mode should be hostname"
  stop_watcher
  ;;
21)
  # The reported failure: the module did not react for half a minute because the
  # log stream delivered nothing and the idle safety poll was slow. The interface
  # watch must catch a tunnel on its own, with a dead logcat AND a slow safety
  # poll, within a couple of seconds.
  export LOGCAT_BIN=$BIN/logcat_exit
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=10\nPOLL_INTERVAL_ACTIVE=10\nPOLL_FULL_INTERVAL=10\nIFACE_WATCH=1\nSETTLE=1\nEVENT_WAIT=3\nLOG=true\n' > "$ROOT/conf"
  load_config
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  t0=$(date +%s)
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "iface watch disabled without events" || { no "iface watch did not disable"; cat "$LOG_FILE"; }
  dt=$(( $(date +%s) - t0 ))
  [ "$dt" -le 3 ] && ok "disable within ${dt}s with dead log and 10s poll" || no "disable took ${dt}s"
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off via iface watch" || no "mode should be off"
  : > "$NETDEV_FILE"
  echo "10-08 00:00:09.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  wait_for "VPN inactive -> Private DNS restored" 60 && ok "restored after iface down" || { no "no restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored" || no "mode should be hostname"
  stop_watcher
  ;;
22)
  # The regression that made v1.1.11 "not work at all": some VPNs expose no
  # recognisable tunnel interface, so the interface watch alone saw nothing and
  # the module waited for the old slow idle safety poll. With a dead log stream
  # too, only the safety poll can catch it -- so it must run fast. Disable within
  # a few seconds, not tens of seconds.
  export LOGCAT_BIN=$BIN/logcat_exit
  printf 'EVENT_MODE=true\nINTERVAL=5\nPOLL_INTERVAL=3\nPOLL_INTERVAL_ACTIVE=3\nPOLL_FULL_INTERVAL=3\nIFACE_WATCH=1\nSETTLE=1\nEVENT_WAIT=3\nLOG=true\n' > "$ROOT/conf"
  load_config
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  t0=$(date +%s)
  # VPN up, visible ONLY via dumpsys: no tunnel interface, no log line.
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "safety poll disabled without events" || { no "poll did not disable"; cat "$LOG_FILE"; }
  dt=$(( $(date +%s) - t0 ))
  [ "$dt" -le 12 ] && ok "disable within ${dt}s for a dumpsys-only VPN" || no "disable took ${dt}s"
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "mode off via safety poll" || no "mode should be off"
  echo "WIFI" > "$TRANSPORT_FILE"
  echo "10-08 00:00:09.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "restored after dumpsys-only VPN down" || { no "no restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored" || no "mode should be hostname"
  stop_watcher
  ;;
23)
  # The user turns Private DNS off between VPN sessions. The next cycle must
  # restore that "off", not an older hostname preference saved by a past cycle.
  export LOGCAT_BIN=$BIN/logcat
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  : > "$LOG_FILE"
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "cycle 1 disabled DNS" || { no "cycle 1 disable"; cat "$LOG_FILE"; }
  : > "$NETDEV_FILE"
  echo "10-08 00:00:09.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "cycle 1 restored DNS" || { no "cycle 1 restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "cycle 1 restored hostname" || no "cycle 1 mode should be hostname"
  echo "off" > "$SETTINGS_DIR/global.private_dns_mode"
  : > "$LOG_FILE"
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "cycle 2 disabled DNS" || { no "cycle 2 disable"; cat "$LOG_FILE"; }
  : > "$NETDEV_FILE"
  echo "10-08 00:00:19.0  1  1 D Vpn     : setting state=DISCONNECTED, reason=agentDisconnect" >> "$FEED_FILE"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "cycle 2 restored DNS" || { no "cycle 2 restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = off ] && ok "user's off preference preserved" || no "user's off was overwritten"
  grep -q '^mode=off' "$STATE_FILE" && ok "off preference saved in state" || no "state should contain mode=off"
  stop_watcher
  ;;
24)
  # Disabling the module in Magisk must restore Private DNS, exactly like
  # uninstalling it. Otherwise a disable while the VPN is up leaves DNS off.
  export LOGCAT_BIN=$BIN/logcat_exit
  echo "WIFI" > "$TRANSPORT_FILE"
  start_daemon
  printf 'Inter-|   Receive\n face |bytes\n    lo: 100 1 0 0 0 0 0 0\n  tun0: 200 2 0 0 0 0 0 0\n' > "$NETDEV_FILE"
  wait_for "VPN active -> Private DNS disabled" 30 && ok "daemon disabled DNS" || { no "daemon did not disable"; cat "$LOG_FILE"; }
  [ -f "$FLAG_FILE" ] && ok "module holds DNS off before disable" || no "flag should be set"
  touch "$MODDIR/disable"
  wait_for "VPN inactive -> Private DNS restored" 30 && ok "disable restored DNS" || { no "disable did not restore"; cat "$LOG_FILE"; }
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "mode restored on disable" || no "mode should be hostname"
  pgrep_watcher && no "daemon still alive after disable" || ok "daemon stopped after disable"
  rm -f "$MODDIR/disable"
  stop_daemon
  ;;
25)
  # DRY_RUN must not create the "module holds DNS off" flag or spam re-asserts.
  export LOGCAT_BIN=$BIN/logcat_exit
  echo "WIFI&VPN" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 1
  wait_for "DRY-RUN: would set" 30 && ok "dry-run logged the intended action" || { no "no dry-run log"; cat "$LOG_FILE"; }
  [ ! -f "$FLAG_FILE" ] && ok "dry-run did not set the flag" || no "dry-run set the flag"
  [ "$(cat "$SETTINGS_DIR/global.private_dns_mode")" = hostname ] && ok "dry-run left mode untouched" || no "dry-run changed mode"
  /bin/sleep 3
  [ "$(grep -c 'changed externally' "$LOG_FILE" 2>/dev/null)" = 0 ] && ok "dry-run did not spam re-asserts" || no "dry-run re-assert spam"
  stop_watcher
  ;;
26)
  # Idle safety polls are cheap interface scans; the full dumpsys runs only on
  # the POLL_FULL_INTERVAL schedule.
  export LOGCAT_BIN=$BIN/logcat_exit
  export DUMPSYS_BIN=$BIN/dumpsys_slow DUMPSYS_DELAY=0 DUMPSYS_MARK=$ROOT/dumpsys.calls
  : > "$DUMPSYS_MARK"
  echo "WIFI" > "$TRANSPORT_FILE"
  start_watcher; /bin/sleep 2
  : > "$DUMPSYS_MARK"
  /bin/sleep 3
  calls=$(wc -l < "$DUMPSYS_MARK" | tr -d ' ')
  [ "$calls" -eq 0 ] && ok "idle polls avoided dumpsys (${calls} calls)" || no "idle polls called dumpsys ${calls} times"
  /bin/sleep 4
  calls=$(wc -l < "$DUMPSYS_MARK" | tr -d ' ')
  [ "$calls" -ge 1 ] && ok "full dumpsys ran on schedule (${calls} calls)" || no "full dumpsys never ran"
  stop_watcher
  ;;
27)
  # The log must rotate instead of growing without bound.
  i=0
  while [ "$i" -lt 30 ]; do
    log_msg "rotation line $i with enough padding to cross the threshold"
    i=$((i + 1))
  done
  [ -f "$LOG_FILE.1" ] && ok "log rotated" || no "log did not rotate"
  [ "$(wc -c < "$LOG_FILE" | tr -d ' ')" -le 400 ] && ok "active log stays small" || no "active log too large"
  ;;
28)
  # Config migration must add current defaults and update known old defaults even
  # when SETTLE was absent (the v1.1.3 migration did not add it).
  cat > "$CONF_FILE" <<'EOF'
EVENT_MODE=true
INTERVAL=5
POLL_INTERVAL=30
POLL_INTERVAL_ACTIVE=5
EVENT_WAIT=4
SETTLE=1
LOG=true
EOF
  mkdir -p "$ROOT/modpath"
  cp "$MOD/private_dns_auto_toggle.conf" "$ROOT/modpath/"
  ui_print(){ :; }
  set_perm_recursive(){ :; }
  set_perm(){ :; }
  MODPATH=$ROOT/modpath
  . "$MOD/customize.sh"
  grep -q '^POLL_INTERVAL=5$' "$CONF_FILE" && ok "old slow poll lowered" || no "POLL_INTERVAL not lowered"
  grep -q '^POLL_INTERVAL_ACTIVE=3$' "$CONF_FILE" && ok "old active interval updated" || no "POLL_INTERVAL_ACTIVE not updated"
  grep -q '^EVENT_WAIT=3$' "$CONF_FILE" && ok "old event wait updated" || no "EVENT_WAIT not updated"
  grep -q '^IFACE_WATCH=1$' "$CONF_FILE" && ok "IFACE_WATCH added" || no "IFACE_WATCH missing"
  grep -q '^POLL_FULL_INTERVAL=10$' "$CONF_FILE" && ok "POLL_FULL_INTERVAL added" || no "POLL_FULL_INTERVAL missing"
  grep -q '^DUMPSYS_TIMEOUT=5$' "$CONF_FILE" && ok "DUMPSYS_TIMEOUT added" || no "DUMPSYS_TIMEOUT missing"
  grep -q '^LOG_MAX_BYTES=262144$' "$CONF_FILE" && ok "LOG_MAX_BYTES added" || no "LOG_MAX_BYTES missing"
  ;;
29)
  # A stale pid file with a reused PID must not be treated as our process.
  pid_write "$ROOT/pidtest" "$$"
  pid_file_alive "$ROOT/pidtest" && ok "live pid file accepted" || no "live pid file rejected"
  echo "$$ 1" > "$ROOT/pidtest"
  pid_file_alive "$ROOT/pidtest" && no "stale start time accepted" || ok "stale start time rejected"
  echo "999999 123" > "$ROOT/pidtest"
  pid_file_alive "$ROOT/pidtest" && no "dead pid accepted" || ok "dead pid rejected"
  ;;
30)
  # Invalid config values fall back to safe defaults instead of a busy loop.
  printf 'IFACE_WATCH=0\nPOLL_INTERVAL=abc\nPOLL_FULL_INTERVAL=0\nSETTLE=x\nEVENT_WAIT=-1\nDNS_MODE=bogus\nLOG=maybe\n' > "$CONF_FILE"
  load_config
  [ "$IFACE_WATCH" = 1 ] && ok "IFACE_WATCH reset" || no "IFACE_WATCH not reset ($IFACE_WATCH)"
  [ "$POLL_INTERVAL" = 5 ] && ok "POLL_INTERVAL reset" || no "POLL_INTERVAL not reset ($POLL_INTERVAL)"
  [ "$POLL_FULL_INTERVAL" = 10 ] && ok "POLL_FULL_INTERVAL reset" || no "POLL_FULL_INTERVAL not reset ($POLL_FULL_INTERVAL)"
  [ "$SETTLE" = 1 ] && ok "SETTLE reset" || no "SETTLE not reset ($SETTLE)"
  [ "$EVENT_WAIT" = 3 ] && ok "EVENT_WAIT reset" || no "EVENT_WAIT not reset ($EVENT_WAIT)"
  [ "$DNS_MODE" = off ] && ok "DNS_MODE reset" || no "DNS_MODE not reset ($DNS_MODE)"
  [ "$LOG" = true ] && ok "LOG reset" || no "LOG not reset ($LOG)"
  ;;

esac

echo "  scenario $N: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ] || exit 1
