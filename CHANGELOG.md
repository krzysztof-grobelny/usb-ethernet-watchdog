# Changelog

All notable changes are listed here. Versions follow [Semantic Versioning](https://semver.org/).

## [0.1.1] - 2026-12-12

- `status --mask-mac` hides the last three octets of the adapter's MAC address
  (shown as `xx:xx:xx`), for screenshots and bug reports.

## [0.1.0] - 2026-12-09

First public release.

- Detects the post-wake "stale link" state of USB Ethernet adapters on the
  `AppleUserECM` driver (interface says `inactive` while frames keep arriving)
  and fixes it by re-enumerating the USB device.
- After a wake, checks right away instead of waiting for three failed checks.
- `usb-ethernet-watchdog` command: `status`, `select`, `doctor`, `logs`,
  `recover`, `test-notify`, `run`, `version`, `help`.
- Adapter picker that lists only adapters on the affected driver (`--all` for
  every USB Ethernet interface); the adapter is remembered by MAC address.
- Three notification modes: `none`, `generic` (osascript), `app` (bundled notifier).
- Config file at `/usr/local/etc/usb-ethernet-watchdog.conf`, kept across reinstalls.
- Log rotation through newsyslog.
- Universal (Apple Silicon + Intel) prebuilt binaries in the release tarball.
