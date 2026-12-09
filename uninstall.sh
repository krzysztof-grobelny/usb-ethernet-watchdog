#!/bin/sh
# Removes usb-ethernet-watchdog. Keeps the config and log unless --purge.
#
#   ./uninstall.sh [--purge]

set -eu

NAME="usb-ethernet-watchdog"
LABEL="it.groob.$NAME"

purge=0
for arg in "$@"; do
    case "$arg" in
        --purge) purge=1 ;;
        -h|--help) echo "Usage: ./uninstall.sh [--purge]   (--purge also removes the config and log)"; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 64 ;;
    esac
done

if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    exec /usr/bin/sudo /bin/sh "$0" "$@"
fi

/bin/launchctl bootout "system/$LABEL" 2>/dev/null || true
/bin/rm -f "/Library/LaunchDaemons/$LABEL.plist"
/bin/rm -f "/usr/local/bin/$NAME"
/bin/rm -rf "/usr/local/libexec/$NAME"
/bin/rm -rf "/var/run/$NAME"
/bin/rm -f "/etc/newsyslog.d/$NAME.conf"
/bin/rm -f "/usr/local/etc/$NAME.conf.example"
/bin/rm -rf "/Applications/USB Ethernet Watchdog Notifier.app"

if [ "$purge" = "1" ]; then
    /bin/rm -f "/usr/local/etc/$NAME.conf"
    /bin/rm -f "/var/log/$NAME.log" "/var/log/$NAME.log".*
    echo "Removed $NAME, its config and its log."
else
    echo "Removed $NAME. Kept /usr/local/etc/$NAME.conf and /var/log/$NAME.log (use --purge to remove them)."
fi
