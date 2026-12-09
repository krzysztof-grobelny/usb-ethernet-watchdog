#!/bin/sh
# Installs (or updates) usb-ethernet-watchdog. Safe to re-run: the config file
# and the adapter selection are kept.
#
#   ./install.sh [--notify=none|generic|app] [--mac XX:XX:XX:XX:XX:XX] [--yes]
#
# Uses the prebuilt binaries in build/ (release tarballs ship them); builds them
# from source when missing, which needs the Xcode Command Line Tools.

set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
NAME="usb-ethernet-watchdog"
LABEL="it.groob.$NAME"
LIBEXEC_DIR="/usr/local/libexec/$NAME"
BIN_LINK="/usr/local/bin/$NAME"
CONFIG_FILE="/usr/local/etc/$NAME.conf"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
NEWSYSLOG_CONF="/etc/newsyslog.d/$NAME.conf"
APP_NAME="USB Ethernet Watchdog Notifier.app"
APP_DEST="/Applications/$APP_NAME"

usage() {
    cat <<EOF
Usage: ./install.sh [options]

  --notify=MODE   none     log only
                  generic  macOS notifications via osascript (default)
                  app      notifications from the bundled notifier app
  --mac MAC       watch this adapter instead of asking (xx:xx:xx:xx:xx:xx)
  --yes, -y       never prompt; pick the adapter only if exactly one is affected
  --help          show this help

Re-running keeps your config. Without --notify the current mode is kept.
EOF
}

notify=""; mac=""; yes=0
while [ $# -gt 0 ]; do
    case "$1" in
        --notify=*) notify="${1#--notify=}" ;;
        --notify) shift; notify="${1:-}" ;;
        --mac=*) mac="${1#--mac=}" ;;
        --mac) shift; mac="${1:-}" ;;
        --yes|-y) yes=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 64 ;;
    esac
    shift
done
case "$notify" in
    ""|none|generic|app) ;;
    *) echo "Invalid --notify=$notify (use none, generic or app)." >&2; exit 64 ;;
esac

if [ "$(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1)" -lt 13 ]; then
    echo "usb-ethernet-watchdog needs macOS 13 or later." >&2
    exit 1
fi

# Keep the current notification mode on re-install.
if [ -z "$notify" ]; then
    notify=$(/usr/bin/sed -n 's/^NOTIFY="\{0,1\}\([a-z]*\)"\{0,1\}.*/\1/p' "$CONFIG_FILE" 2>/dev/null | /usr/bin/tail -n 1)
    notify=${notify:-generic}
fi

# Build missing binaries as the invoking user, before asking for sudo, so a git
# checkout does not end up with root-owned build files.
if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    if [ ! -x "$ROOT/build/usb-reenumerate" ] || { [ "$notify" = "app" ] && [ ! -d "$ROOT/build/$APP_NAME" ]; }; then
        if [ "$notify" = "app" ]; then /bin/sh "$ROOT/build.sh" --app; else /bin/sh "$ROOT/build.sh"; fi
    fi
    echo "Installing needs administrator rights."
    set -- "--notify=$notify"
    [ -n "$mac" ] && set -- "$@" "--mac=$mac"
    [ "$yes" = "1" ] && set -- "$@" --yes
    exec /usr/bin/sudo /bin/sh "$0" "$@"
fi

[ -x "$ROOT/build/usb-reenumerate" ] || { echo "Missing build/usb-reenumerate; run ./build.sh first." >&2; exit 1; }
if [ "$notify" = "app" ] && [ ! -d "$ROOT/build/$APP_NAME" ]; then
    echo "Missing build/$APP_NAME; run ./build.sh --app first." >&2
    exit 1
fi

echo "Installing $NAME"

# Program files.
/usr/bin/install -d -o root -g wheel -m 0755 "$LIBEXEC_DIR" /usr/local/bin /usr/local/etc
/usr/bin/install -o root -g wheel -m 0755 "$ROOT/bin/$NAME" "$LIBEXEC_DIR/$NAME"
/usr/bin/install -o root -g wheel -m 0755 "$ROOT/build/usb-reenumerate" "$LIBEXEC_DIR/usb-reenumerate"
/bin/ln -sf "$LIBEXEC_DIR/$NAME" "$BIN_LINK"
/usr/bin/install -o root -g wheel -m 0644 "$ROOT/etc/newsyslog.d/$NAME.conf" "$NEWSYSLOG_CONF"
/usr/bin/install -o root -g wheel -m 0644 "$ROOT/etc/$NAME.conf.example" "/usr/local/etc/$NAME.conf.example"

# Config: create once, then only update NOTIFY.
if [ ! -f "$CONFIG_FILE" ]; then
    /usr/bin/install -o root -g wheel -m 0644 "$ROOT/etc/$NAME.conf.example" "$CONFIG_FILE"
fi
/usr/sbin/chown root:wheel "$CONFIG_FILE"
/bin/chmod 0644 "$CONFIG_FILE"
tmp="$CONFIG_FILE.tmp.$$"
/usr/bin/awk -v value="$notify" '
    !done && /^#?[ ]*NOTIFY=/ { print "NOTIFY=\"" value "\""; done = 1; next }
    { print }
    END { if (!done) print "NOTIFY=\"" value "\"" }
' "$CONFIG_FILE" > "$tmp" && /bin/mv "$tmp" "$CONFIG_FILE"
/bin/chmod 0644 "$CONFIG_FILE"

# Notifier app: present only in app mode.
if [ "$notify" = "app" ]; then
    /bin/rm -rf "$APP_DEST"
    /usr/bin/ditto "$ROOT/build/$APP_NAME" "$APP_DEST"
    /usr/bin/xattr -dr com.apple.quarantine "$APP_DEST" 2>/dev/null || true
elif [ -d "$APP_DEST" ]; then
    /bin/rm -rf "$APP_DEST"
fi
/usr/bin/xattr -d com.apple.quarantine "$LIBEXEC_DIR/usb-reenumerate" 2>/dev/null || true

# Adapter selection: explicit MAC, or ask when none is configured yet.
if [ -n "$mac" ]; then
    "$BIN_LINK" select --mac "$mac"
elif ! /usr/bin/grep -Eq '^ADAPTER_MAC="?[0-9a-fA-F:]{17}' "$CONFIG_FILE"; then
    if [ "$yes" = "1" ] || [ ! -t 0 ]; then
        "$BIN_LINK" select --yes || echo "No adapter selected yet. Plug it in and run: sudo $NAME select"
    else
        "$BIN_LINK" select || echo "No adapter selected yet. Plug it in and run: sudo $NAME select"
    fi
fi

# LaunchDaemon (re)load.
/usr/bin/install -o root -g wheel -m 0644 "$ROOT/launchd/$LABEL.plist" "$PLIST"
/bin/launchctl bootout "system/$LABEL" 2>/dev/null || true
/bin/launchctl bootstrap system "$PLIST"
/bin/launchctl enable "system/$LABEL"

echo
echo "Installed. Notifications: $notify."
if [ "$notify" != "none" ] && [ "$yes" != "1" ] && [ -t 0 ]; then
    echo "Sending a test notification; allow notifications if macOS asks."
    "$BIN_LINK" test-notify || true
fi
[ "$notify" = "generic" ] && echo "Tip: ./install.sh --notify=app shows notifications under this tool's own name."
echo
"$BIN_LINK" status || true
