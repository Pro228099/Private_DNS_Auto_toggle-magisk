# Changelog

## v1.2.0
- Energy: idle safety polls now do a cheap interface scan; the full
  `dumpsys connectivity` probe runs only every `POLL_FULL_INTERVAL` seconds
  (10s by default) instead of every `POLL_INTERVAL`. While Private DNS is held
  off the poll stays fast and full, so restore latency is unchanged.
- Added `DUMPSYS_TIMEOUT` and wrapped `dumpsys` in `timeout` when available, so
  a hung probe cannot stall the watcher.
- Fixed: the user's own Private DNS `off` (or a changed mode) between VPN
  sessions is now saved and restored instead of being overwritten by a stale
  hostname preference.
- Fixed: disabling the module in Magisk now restores Private DNS, matching
  uninstall behaviour.
- `action.sh` now restarts the daemon after the one-shot check, so config edits
  apply without a reboot.
- Added a reconcile lock and atomic state writes; the event, safety and
  interface loops can no longer mutate settings/state concurrently.
- PID files now include process start time, so a stale PID after a reboot cannot
  kill an unrelated process.
- Hardened supervisor lock acquisition against a second daemon starting in the
  small window before the owner writes its PID.
- `DRY_RUN` no longer creates the state flag or spams re-assurance logs.
- Log rotation via `LOG_MAX_BYTES` (256 KiB default).
- Config values are validated; typos fall back to safe defaults instead of
  causing busy loops or broken `sleep` calls.
- Installer migration fixed: old configs are updated to current latency defaults
  even when `SETTLE` was missing, and new keys are added.
- `/proc/net/dev` headers no longer count as interfaces.
- `settings` detection uses `command -v`; module dir resolution works when a
  script is invoked without a slash.
- CI: validates tag/version match, runs ShellCheck, retries the `update.json`
  push, and purges the changelog from the jsDelivr cache too.
- Tests: scenarios 23-30 cover the new behaviour; scenario discovery is automatic.

## v1.1.13
- Added an update button in the Magisk app (`updateJson` in `module.prop`).
  Magisk now checks `update.json` and offers a one-tap update when a newer
  version is released. CI refreshes `update.json` on every release so the button
  never goes stale.

## v1.1.12
- Fix: a VPN visible only through `dumpsys` (no `tun*` interface, no `Vpn` log
  line) waited for the old 30s safety poll. Default `POLL_INTERVAL` is now 5s,
  and the installer lowers a stale `POLL_INTERVAL=30` on upgrade, so the update
  takes effect without a reinstall.
- The interface watch still catches a tunnel interface within a second.

## v1.1.11
- Added an always-on interface watch so a tunnel appearing is noticed within a
  second even when the `Vpn` log stream is silent, buffered, or dead.

## v1.1.10
- CI: one build per version (tag-triggered), not two.

## v1.1.9
- Instant disable: the event path no longer calls `dumpsys`; ~1s restore.

## v1.1.8
- Shaved ~2s off the VPN toggle latency.

## v1.1.7
- Run the watcher as a detached daemon so the auto-restore survives.
