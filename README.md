# USB Ethernet Watchdog

[![CI](https://github.com/krzysztof-grobelny/usb-ethernet-watchdog/actions/workflows/ci.yml/badge.svg)](https://github.com/krzysztof-grobelny/usb-ethernet-watchdog/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Your Mac wakes from sleep and the wired network is gone. The Ethernet port in
your USB-C hub shows **"Cable Unplugged"** / `status: inactive`, even though
the cable is plugged in. Re-plugging the cable doesn't help. Unplugging the
whole hub does.

This is a small macOS background service that detects this state and fixes it
within about 30 seconds of a wake, with no reboot and no replugging.

- Works with USB Ethernet adapters that macOS runs on its generic
  **`AppleUserECM`** driver. This includes most hubs and dongles with a
  **Realtek RTL8153** chip, for example Satechi USB-C hubs (see [Devices](#devices)).
- macOS 13 Ventura or later, Apple Silicon and Intel.
- No kernel extension, no third-party driver, no SIP changes. It uses the same
  USB re-enumeration that happens when you unplug and replug a device.

```
$ usb-ethernet-watchdog status
USB Ethernet Watchdog 0.1.1

  Adapter     USB 10/100/1000 LAN (0bda:8153, 00:e0:4c:xx:xx:xx)
  Interface   en6  ● active
  Driver      AppleUserECM (affected by the wake bug)
  Route       default via en6

  Daemon      ● running (checks every 20 s)
  Notify      generic
  Watchdog    armed · failed checks 0/3 · attempts 0/6
  Problem     none
  Recoveries  3 (last 2026-12-08 13:52:17)
  Last check  2026-12-09 08:14:20
```

## Contents

- [The bug](#the-bug)
- [How the watchdog fixes it](#how-the-watchdog-fixes-it)
- [Install](#install)
- [Usage](#usage)
- [Configuration](#configuration)
- [Devices](#devices)
- [Research notes](#research-notes)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [Building from source and development](#building-from-source-and-development)
- [FAQ](#faq)
- [License](#license)

## The bug

### Symptoms

After some (not all) wakes from sleep:

- System Settings → Network shows the USB Ethernet service as **Cable Unplugged**
  or **Not Connected**;
- `ifconfig en6` (your interface number may differ) says `status: inactive`;
- Wi-Fi takes over, or you are offline if Wi-Fi is off;
- replugging the Ethernet cable, `ifconfig en6 down` / `up`, or turning the
  network service off and on in System Settings does **not** bring it back;
- unplugging and replugging the hub, or a reboot, does.

### What is actually going on

Many USB Ethernet chips, the Realtek RTL8153 among them, can present themselves
as a standard **CDC-ECM** device ("Ethernet over USB"). macOS has no Realtek
driver for these chips, so it binds them to its generic DriverKit driver,
`com.apple.DriverKit.AppleUserECM`.

A CDC-ECM device reports cable connect and disconnect events to the host as
*link-state notifications*. After some wakes, `AppleUserECM` stops processing
these notifications. The adapter itself is fine. It keeps receiving frames from
the network, and its packet counters keep going up. But macOS keeps the last
link state it saw before sleep, "down", so it never brings the interface up or
starts DHCP.

So the giveaway is this combination:

| Check | Value |
|---|---|
| `ifconfig enX` | `status: inactive` |
| `netstat -I enX -b`, input packets | still increasing |

A really unplugged cable shows `inactive` with **no** incoming frames. The
watchdog uses exactly this difference to tell the two cases apart.

### What fixes it, and what doesn't

| Action | Result |
|---|---|
| Replug the Ethernet cable | ✘ no change |
| `ifconfig enX down` / `up` | ✘ no change |
| Turn the network service off and on (`networksetup`) | ✘ no change |
| Kill the `AppleUserECM` driver process so it restarts | ⚠ link may come back, but this was followed by **kernel panics** ("crashed too many times") |
| **USB re-enumeration** of the adapter | ✔ link back in about 3 seconds |
| Replug the hub | ✔ (this is a re-enumeration by hand) |

USB re-enumeration asks macOS to drop the device and attach it again, exactly
as if it had been unplugged. The driver is torn down and started fresh through
the normal unplug path, and it reads the current link state correctly.

## How the watchdog fixes it

A LaunchDaemon runs `usb-ethernet-watchdog run` every 20 seconds:

1. Find the selected adapter by its MAC address in the IORegistry. From there
   it gets the current interface name (`en6`, `en8`, …), the USB
   vendor:product ID and the driver. This works whichever port or hub you use.
2. If the adapter is not connected, wait (and notify once if it was there before).
3. If the link is `active`, everything is fine. The watchdog *arms* itself only
   after it has seen the link active once, so a Mac that is never on a cable
   is never touched.
4. If the link is `inactive`, count failed checks. Normally it waits for
   **3 failed checks** (about a minute). **Right after a wake** (detected from
   `kern.waketime`) it waits only 10 seconds, then checks right away.
5. Before acting, sample the received-frames counter for 5 seconds:
   - **frames arriving** means the stale link state: re-enumerate the adapter;
   - **no frames** means the cable is really unplugged or the switch is off:
     do nothing, notify, and keep waiting.
6. After a recovery attempt, wait up to 25 seconds for the link. Attempts are
   spaced 5 minutes apart, at most 6 per outage.
7. Notify you when the link is down, with a reminder every 15 minutes, when it
   is back, and when recovery gives up.

Everything is logged to `/var/log/usb-ethernet-watchdog.log` (rotated by
newsyslog at 1 MB, 5 copies kept).

## Install

### Option 1: release download (recommended, no developer tools needed)

Open **Terminal** and paste:

```sh
curl -fsSL https://github.com/krzysztof-grobelny/usb-ethernet-watchdog/releases/latest/download/usb-ethernet-watchdog.tar.gz | tar xz
cd usb-ethernet-watchdog
./install.sh
```

The installer:

1. asks for your administrator password;
2. lists the USB Ethernet adapters on the affected driver and asks which one
   to watch (with only one, it picks it automatically);
3. starts the background service;
4. sends a test notification. **Allow** notifications if macOS asks.

The release contains universal (Apple Silicon + Intel) binaries, signed ad hoc.
Downloading with `curl` as above does not mark the files as quarantined, so
Gatekeeper does not complain. If you downloaded the `.tar.gz` **with a
browser** instead, clear the quarantine flag before installing:

```sh
xattr -dr com.apple.quarantine usb-ethernet-watchdog
```

You can verify the download against the `.sha256` file attached to each release.

### Option 2: from a git clone

Needs the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is
not needed.

```sh
git clone https://github.com/krzysztof-grobelny/usb-ethernet-watchdog.git
cd usb-ethernet-watchdog
./install.sh
```

`install.sh` builds the small native helper first, then installs.

### Installer options

```
./install.sh [--notify=none|generic|app] [--mac XX:XX:XX:XX:XX:XX] [--yes]
```

| Option | Meaning |
|---|---|
| `--notify=none` | No notifications. Log only. |
| `--notify=generic` | *(default)* Native macOS notifications through `osascript`. macOS shows them as coming from **Script Editor** and asks permission for Script Editor. |
| `--notify=app` | Installs a tiny notifier app (`/Applications/USB Ethernet Watchdog Notifier.app`) so notifications carry this tool's own name and can be managed separately in System Settings → Notifications. |
| `--mac MAC` | Watch this adapter without asking. |
| `--yes` | Never prompt (for scripted installs). Picks the adapter only if exactly one is affected. |

Re-running `./install.sh` updates the program and keeps your configuration and
adapter selection. Without `--notify` it keeps the current notification mode.

### What gets installed

| Path | What |
|---|---|
| `/usr/local/bin/usb-ethernet-watchdog` | the command (symlink) |
| `/usr/local/libexec/usb-ethernet-watchdog/` | the script and the `usb-reenumerate` helper |
| `/usr/local/etc/usb-ethernet-watchdog.conf` | your configuration |
| `/Library/LaunchDaemons/it.groob.usb-ethernet-watchdog.plist` | the background service |
| `/etc/newsyslog.d/usb-ethernet-watchdog.conf` | log rotation |
| `/var/log/usb-ethernet-watchdog.log` | the log |
| `/var/run/usb-ethernet-watchdog/` | runtime state (cleared on reboot) |
| `/Applications/USB Ethernet Watchdog Notifier.app` | only with `--notify=app` |

## Usage

```
usb-ethernet-watchdog <command>
```

| Command | What it does |
|---|---|
| `status [--mask-mac]` | Adapter, link, driver, service and recovery state at a glance. `--mask-mac` hides the last three MAC octets. |
| `doctor` | Checks the whole setup and prints a fix for anything wrong. Detects the stale link state live. |
| `select` | Choose which adapter to watch. `--all` also lists adapters on other drivers; `--mac MAC` sets one directly. |
| `logs` | Follow the log. `logs -n 50` prints the last 50 lines. |
| `recover` | Re-enumerate the adapter now (the same fix the daemon applies). |
| `test-notify` | Send a test notification. |
| `run` | One watchdog check (what launchd runs every 20 s). |
| `version`, `help` | |

`select`, `recover`, `test-notify` and `run` need administrator rights and ask
for your password through `sudo` when needed.

Output uses colours and symbols in a terminal, and plain text when piped or
when [`NO_COLOR`](https://no-color.org) is set.

Picking an adapter:

```
$ sudo usb-ethernet-watchdog select
Select the adapter to watch

  #  IFACE  ADAPTER              USB ID     MAC                LINK     DRIVER
  1  en6    USB 10/100/1000 LAN  0bda:8153  00:e0:4c:xx:xx:xx  active   AppleUserECM ⚠ affected

  ✔ Watching USB 10/100/1000 LAN on en6 (00:e0:4c:xx:xx:xx).
```

The adapter is remembered by MAC address, so it is found again on any port,
through any hub, and under any interface name.

## Configuration

`/usr/local/etc/usb-ethernet-watchdog.conf` is a plain `KEY="value"` file.
Edit it with `sudo nano /usr/local/etc/usb-ethernet-watchdog.conf`. Changes
apply on the next check; no restart is needed. Every setting is documented in
the file. The main ones:

| Key | Default | Meaning |
|---|---|---|
| `ADAPTER_MAC` | *(set by `select`)* | Adapter to watch |
| `NOTIFY` | `generic` | `none`, `generic` or `app` |
| `FAIL_THRESHOLD` | `3` | Failed checks before recovery (skipped right after a wake) |
| `WAKE_SETTLE_SECONDS` | `10` | Grace period after a wake |
| `RETRY_INTERVAL_SECONDS` | `300` | Minimum time between recovery attempts |
| `MAX_ATTEMPTS` | `6` | Attempts per outage |
| `REMIND_INTERVAL_SECONDS` | `900` | "Still down" reminder interval |
| `ENABLE_USB_REENUMERATE` | `1` | The fix. Leave it on. |
| `ENABLE_SERVICE_TOGGLE`, `ENABLE_IFCONFIG_BOUNCE` | `0` | Older stages that did not help; kept for experiments |
| `ENABLE_DRIVER_KILL` | `0` | **Dangerous**: kills the driver process. It was followed by kernel panics. |

The file is run by a root shell, so it must stay owned by root and writable
only by root. The watchdog refuses to read it otherwise.

## Devices

### Confirmed

| Device | Chip | USB ID | macOS | Result |
|---|---|---|---|---|
| Satechi USB-C hub (Ethernet port reports as "USB 10/100/1000 LAN") | Realtek RTL8153 | `0bda:8153` | 27 (Apple Silicon) | Bug reproduced, fixed by re-enumeration |

### Probably affected (same chip, not yet confirmed)

These adapters are documented to use the Realtek RTL8153. On a current Mac they
run on `AppleUserECM`, so they are likely to show the same bug. If you have one,
please send a [device report](https://github.com/krzysztof-grobelny/usb-ethernet-watchdog/issues/new?template=device-report.yml).

| Device | Source for the chip |
|---|---|
| TP-Link UE300C | [tp-link.com](https://www.tp-link.com/us/products/details/ue300c.html) |
| Dell DA200 | [Gentoo wiki (lsusb)](https://wiki.gentoo.org/wiki/Dell_DA200) |
| StarTech US1GC30A | [datasheet](https://media.startech.com/cms/pdfs/us1gc30a_datasheet.pdf) |
| Plugable USBC-TE1000 | [plugable.com](https://plugable.com/products/usbc-te1000) |
| Anker USB-C to Ethernet adapter | [NANOG list](https://seclists.org/nanog/2018/May/154) |
| Anker USB-C hub | [teardown](https://gigazine.net/gsc_news/en/20220406-macbook-pro-usb-c-hub) |
| Belkin USB-C to Ethernet adapter | [OpenWrt forum](https://forum.openwrt.org/t/belkin-usb-c-lan/122043) |

Some brands ship the same Realtek chip family under their own USB vendor ID,
for example Lenovo (`17ef:…`), Microsoft Surface (`045e:…`) and Samsung
(`04e8:…`); see the device table in the
[Linux r8152 driver](https://github.com/torvalds/linux/blob/master/drivers/net/usb/r8152.c).
The watchdog does not care about the vendor: it looks at the **driver**. Any
adapter on `AppleUserECM` is listed by `select`.

Not affected: adapters with their own macOS driver, for example many ASIX
AX88179 ones. `usb-ethernet-watchdog select --all` shows each adapter's driver.

### Intel Macs

Older macOS releases and some Intel Macs use the kext `AppleUSBECM` instead of
`AppleUserECM`. The watchdog treats both as affected, but this is **untested on
Intel**. Reports are welcome.

### Several identical adapters

The watchdog watches one adapter. If two adapters with the same USB ID are
connected, re-enumeration may hit the other one (IOKit picks the first match).
This is harmless, but it may not fix the stuck one.

## Research notes

How the fix was found, in case it helps someone dig further.

- **Diagnosis.** On the affected Mac (Apple Silicon MacBook Pro, macOS 27), the
  RTL8153 in a Satechi hub binds to `AppleUserECM` through its CDC
  Communications Control interface. After the failing wakes, `ifconfig` said
  `inactive` while the `netstat` input counter kept increasing. The adapter
  was receiving traffic, so the problem was in the driver's link-state
  handling, not in the cable, the switch or the chip.
- **First attempts.** `ifconfig down/up` and toggling the network service
  changed nothing. Restarting the driver by killing the
  `com.apple.DriverKit.AppleUserECM` process sometimes brought the link back,
  but it was followed by kernel panics ("AppleUserECM crashed too many times")
  on 2026-11-27 and 2026-11-29. That stage is now off by default and marked
  dangerous.
- **The fix.** A USB re-enumeration (`USBDeviceReEnumerate` through IOKit, see
  [`src/usb-reenumerate.c`](src/usb-reenumerate.c)) tears the driver down
  through the normal unplug path. The link was back within about 3 seconds
  (confirmed 2026-12-08), with no panics since.
- **Why there is no driver-side fix.** The RTL8153 has two USB
  configurations: a Realtek vendor mode and a standard CDC-ECM mode. Linux has
  a vendor driver (`r8152`) that switches the chip to vendor mode. On macOS,
  Realtek's own driver is effectively unavailable on Apple Silicon, so every
  RTL8153 runs in CDC-ECM mode on Apple's generic driver.
- **Similar reports.** No public report found describes exactly this
  combination ("inactive" while frames arrive, fixed by re-enumeration), but
  many describe USB Ethernet not coming back after sleep:
  - [Apple Community: Realtek docks on AppleUserECM losing link, M1 Big Sur](https://discussions.apple.com/thread/252387604)
  - [Apple Community: USB Ethernet through a dock not reconnecting after sleep, M3 Sonoma](https://discussions.apple.com/thread/255458575)
  - [Gist on USB Ethernet adapters on macOS, with comments about sleep failures on Sequoia and macOS 26](https://gist.github.com/MadLittleMods/3005bb13f7e7178e1eaa9f054cc547b0)
  - [Plugable: an earlier, different RTL8153 sleep issue in macOS's driver (broadcast storm, fixed in Big Sur 11.3)](https://kb.plugable.com/776031)

If you know of an Apple Feedback ID or a better explanation of the driver
behaviour, please open an issue.

## Troubleshooting

Start with:

```sh
usb-ethernet-watchdog doctor
```

It checks the service, helper, config, adapter, driver, link, log rotation and
notifications, and prints the command to fix anything that is wrong.

| Problem | What to do |
|---|---|
| `select` lists no adapters | The adapter is not on an affected driver, or not connected. `sudo usb-ethernet-watchdog select --all` shows every USB Ethernet interface and its driver. |
| No notifications in `generic` mode | System Settings → Notifications → **Script Editor** → allow. Then `usb-ethernet-watchdog test-notify`. |
| No notifications in `app` mode | System Settings → Notifications → **USB Ethernet Watchdog** → allow. |
| Link down, watchdog does nothing | `usb-ethernet-watchdog logs -n 50`. If it says "no frames arriving", the cable or switch is really down and the watchdog is right not to act. |
| Want to fix it right now | `sudo usb-ethernet-watchdog recover` |
| "Refusing to read …conf" | `sudo chown root:wheel /usr/local/etc/usb-ethernet-watchdog.conf && sudo chmod 644 /usr/local/etc/usb-ethernet-watchdog.conf` |
| Service state | `sudo launchctl print system/it.groob.usb-ethernet-watchdog` |

## Uninstall

From the folder you installed from (or a fresh download):

```sh
./uninstall.sh          # keeps your config and log
./uninstall.sh --purge  # removes them too
```

## Building from source and development

```
bin/usb-ethernet-watchdog      the command and daemon logic (POSIX sh)
src/usb-reenumerate.c          IOKit helper that re-enumerates a USB device
src/notifier/                  optional notifier app (Swift)
launchd/                       LaunchDaemon plist
etc/                           config example and newsyslog rule
build.sh                       builds build/usb-reenumerate [and the app with --app]
install.sh, uninstall.sh
tests/run.sh                   tests against fake system tools (no root, no hardware)
```

```sh
./build.sh --app       # universal binaries into build/
sh tests/run.sh        # runs anywhere, needs no adapter
shellcheck -s sh bin/usb-ethernet-watchdog install.sh uninstall.sh build.sh tests/run.sh
```

The watchdog is a shell script on purpose: it is short, readable, and easy to
audit before you give it root. The only compiled parts are the re-enumeration
helper, because that needs IOKit, and the optional notifier app.

Releases: bump `VERSION` in `bin/usb-ethernet-watchdog`, add a `CHANGELOG.md`
entry, then tag `vX.Y.Z`. GitHub Actions builds the universal binaries and
publishes the tarball.

## FAQ

**Is it safe?** By default it does one thing to your system: a USB
re-enumeration of the adapter you selected, and only when the adapter is
provably receiving frames while macOS says the link is down. That is the same
as replugging it. It never kills drivers unless you turn that on yourself.

**Does it use battery?** One short check every 20 seconds, which mostly reads
the IORegistry. It is not measurable in practice.

**Does it work if I have no Ethernet cable most of the time?** Yes. When the
cable is unplugged no frames arrive, so it does nothing. When the adapter is
not connected it just waits.

**Why not a `.pkg` installer?** A `.pkg` without a paid Apple Developer ID gets
blocked by Gatekeeper, which is harder to get past than pasting one line into
Terminal. It may come later.

**Will Apple fix this?** Hopefully. If the bug disappears in a future macOS
release, uninstall the watchdog, or just leave it running: it will never have
anything to do.

## License

[MIT](LICENSE) © 2026 groob.it Krzysztof Grobelny
