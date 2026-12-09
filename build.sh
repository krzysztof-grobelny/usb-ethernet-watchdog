#!/bin/sh
# Builds the native parts into build/:
#   build/usb-reenumerate                         (always; universal arm64 + x86_64)
#   build/USB Ethernet Watchdog Notifier.app      (with --app; universal)
#
# Needs the Xcode Command Line Tools (`xcode-select --install`). Release
# tarballs ship these prebuilt, so end users never run this script.

set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
OUT="$ROOT/build"
APP_NAME="USB Ethernet Watchdog Notifier.app"
EXECUTABLE="USBEthernetWatchdogNotifier"
MIN_MACOS="13.0"

build_app=0
for arg in "$@"; do
    case "$arg" in
        --app) build_app=1 ;;
        -h|--help) echo "Usage: ./build.sh [--app]"; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 64 ;;
    esac
done

if ! /usr/bin/xcrun --find clang >/dev/null 2>&1; then
    echo "The Xcode Command Line Tools are needed to build from source." >&2
    echo "Install them with: xcode-select --install" >&2
    echo "Or download a release, which ships prebuilt binaries:" >&2
    echo "  https://github.com/krzysztof-grobelny/usb-ethernet-watchdog/releases/latest" >&2
    exit 1
fi

/bin/mkdir -p "$OUT"

echo "Building usb-reenumerate"
/usr/bin/xcrun clang -O2 -Wall -Wextra -Werror \
    -arch arm64 -arch x86_64 -mmacosx-version-min="$MIN_MACOS" \
    -framework IOKit -framework CoreFoundation \
    "$ROOT/src/usb-reenumerate.c" -o "$OUT/usb-reenumerate"
/usr/bin/codesign --force --sign - "$OUT/usb-reenumerate"

if [ "$build_app" = "1" ]; then
    echo "Building $APP_NAME"
    app="$OUT/$APP_NAME"
    /bin/rm -rf "$app"
    /bin/mkdir -p "$app/Contents/MacOS"
    /bin/cp "$ROOT/src/notifier/Info.plist" "$app/Contents/Info.plist"
    tmp=$(/usr/bin/mktemp -d)
    # A private module cache keeps build/ small and builds reproducible.
    for arch in arm64 x86_64; do
        /usr/bin/xcrun swiftc -O \
            -target "$arch-apple-macos$MIN_MACOS" \
            -module-cache-path "$tmp/cache" \
            -framework AppKit -framework UserNotifications \
            "$ROOT/src/notifier/main.swift" -o "$tmp/$arch"
    done
    /usr/bin/lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$app/Contents/MacOS/$EXECUTABLE"
    /bin/rm -rf "$tmp"
    /usr/bin/codesign --force --deep --sign - "$app"
fi

echo "Done: $OUT"
