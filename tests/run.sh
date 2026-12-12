#!/bin/sh
# shellcheck disable=SC2016 # Fake tools are single-quoted on purpose.
# Tests for bin/usb-ethernet-watchdog against fake system tools. No root, no
# hardware: the fakes read their answers from files in $WORK.
#
# The fake IORegistry holds two USB Ethernet adapters: an RTL8153 on
# AppleUserECM (en9, affected) and an ASIX adapter on its own driver (en10).

set -u

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
CLI="$ROOT/bin/usb-ethernet-watchdog"
WORK=$(/usr/bin/mktemp -d)
trap '/bin/rm -rf "$WORK"' EXIT
FAKES="$WORK/bin"
/bin/mkdir -p "$FAKES"

RTL_MAC="00:e0:4c:68:00:01"
ASIX_MAC="00:0e:c6:00:00:02"

fake() { printf '#!/bin/sh\n%s\n' "$2" > "$FAKES/$1"; /bin/chmod +x "$FAKES/$1"; }

cat > "$WORK/ioreg.txt" <<'EOF'
+-o USB 10/100/1000 LAN@00245000  <class IOUSBHostDevice, id 0x100001, registered, matched, active, busy 0 (1 ms), retain 20>
  | {
  |   "USB Product Name" = "USB 10_100_1000 LAN"
  |   "idVendor" = 3034
  |   "idProduct" = 33107
  | }
  |
  +-o CDC Communications Control@0  <class IOUSBHostInterface, id 0x100002, registered, matched, active, busy 0 (1 ms), retain 9>
  | | {
  | |   "idVendor" = 3034
  | | }
  | |
  | +-o AppleUserECM  <class IOUserNetworkEthernet, id 0x100003, registered, matched, active, busy 0 (1 ms), retain 21>
  |   | {
  |   |   "IOMACAddress" = <00e04c680001>
  |   | }
  |   |
  |   +-o IOSkywalkLegacyEthernet  <class IOSkywalkLegacyEthernet, id 0x100004, !registered, !matched, active, busy 0, retain 8>
  |     +-o en9  <class IOSkywalkLegacyEthernetInterface, id 0x100005, registered, matched, active, busy 0, retain 10>
  |         {
  |           "BSD Name" = "en9"
  |         }
  |
  +-o CDC Data@1  <class IOUSBHostInterface, id 0x100006, registered, matched, active, busy 0, retain 7>
+-o AX88179@00100000  <class IOUSBHostDevice, id 0x200001, registered, matched, active, busy 0 (1 ms), retain 20>
  | {
  |   "idVendor" = 2965
  |   "idProduct" = 6032
  | }
  |
  +-o AX88179 Interface@0  <class IOUSBHostInterface, id 0x200002, registered, matched, active, busy 0, retain 9>
    +-o AX88179Driver  <class IOEthernetController, id 0x200003, registered, matched, active, busy 0, retain 9>
      | {
      |   "IOMACAddress" = <000ec6000002>
      | }
      |
      +-o en10  <class IOEthernetInterface, id 0x200004, registered, matched, active, busy 0, retain 9>
          {
            "BSD Name" = "en10"
          }

EOF

fake ioreg 'cat "'"$WORK"'/ioreg.txt"'
fake ifconfig 'printf "%s: flags=8863<UP>\n\tstatus: %s\n" "$1" "$(cat "'"$WORK"'/link")"'
fake route 'exit 0'
fake logger 'exit 0'
fake launchctl 'exit 1'
fake sysctl 'printf "{ sec = %s, usec = 0 } Wed Dec  9 07:17:43 2026\n" "$(cat "'"$WORK"'/waketime")"'
# The received-packet counter grows by $WORK/rx_step on every netstat call.
fake netstat 'n=$(($(cat "'"$WORK"'/rx") + $(cat "'"$WORK"'/rx_step"))); echo "$n" > "'"$WORK"'/rx"
printf "Name Mtu Network Address Ipkts\nen9 1500 <Link#13> 00:e0:4c:68:00:01 %s\n" "$n"'
# Re-enumeration fixes the stale state, as the real helper does.
fake reenumerate 'echo "$*" >> "'"$WORK"'/reenumerate_calls"; echo active > "'"$WORK"'/link"'

export UEW_CONFIG="$WORK/conf" UEW_STATE_DIR="$WORK/state" UEW_LOG_FILE="$WORK/log" UEW_ALLOW_NONROOT=1 NO_COLOR=1

write_config() {
    cat > "$WORK/conf" <<EOF
ADAPTER_MAC="$RTL_MAC"
NOTIFY="none"
STALE_SAMPLE_SECONDS=0
RECOVERY_WAIT_SECONDS=2
WAKE_SETTLE_SECONDS=0
IOREG_BIN="$FAKES/ioreg"
IFCONFIG_BIN="$FAKES/ifconfig"
ROUTE_BIN="$FAKES/route"
LOGGER_BIN="$FAKES/logger"
LAUNCHCTL_BIN="$FAKES/launchctl"
SYSCTL_BIN="$FAKES/sysctl"
NETSTAT_BIN="$FAKES/netstat"
REENUMERATE_BIN="$FAKES/reenumerate"
EOF
}

cli() { /bin/sh "$CLI" "$@" > "$WORK/out" 2>&1; }

# Fresh state, armed by one run with a working link.
arm() {
    /bin/rm -rf "$WORK/state" "$WORK/reenumerate_calls"
    write_config
    echo 0 > "$WORK/rx"; echo "$1" > "$WORK/rx_step"; echo 100 > "$WORK/waketime"
    echo active > "$WORK/link"; cli run
    echo inactive > "$WORK/link"
}

failures=0
check() {
    if [ "$2" = "$3" ]; then
        echo "ok   - $1"
    else
        echo "FAIL - $1 (expected '$3', got '$2')"
        sed 's/^/       /' "$WORK/out"
        failures=$((failures + 1))
    fi
}
calls() { if [ -e "$WORK/reenumerate_calls" ]; then /usr/bin/wc -l < "$WORK/reenumerate_calls" | tr -d ' '; else echo 0; fi; }

# --- discovery and selection ---
write_config
cli select --yes
check "select: picks the only AppleUserECM adapter" "$(grep ADAPTER_MAC "$WORK/conf")" "ADAPTER_MAC=\"$RTL_MAC\""
check "select: lists the affected adapter" "$(grep -c '^ *1 *en9 ' "$WORK/out")" 1
check "select: hides adapters on other drivers" "$(grep -c 'en10' "$WORK/out")" 0

cli select --all --yes
check "select --all --yes: refuses to guess between two adapters" "$(grep -c 'Found 2 adapters' "$WORK/out")" 1

cli select --mac 00:0E:C6:00:00:02
check "select --mac: stores the MAC in lower case" "$(grep ADAPTER_MAC "$WORK/conf")" "ADAPTER_MAC=\"$ASIX_MAC\""

cli select --mac nonsense; status=$?
check "select --mac: rejects an invalid MAC" "$status" 1

write_config
echo active > "$WORK/link"
cli status
check "status: shows the adapter's interface" "$(grep -c 'Interface   en9' "$WORK/out")" 1
check "status: shows the full MAC by default" "$(grep -c "$RTL_MAC" "$WORK/out")" 1

cli status --mask-mac
check "status --mask-mac: keeps the vendor octets" "$(grep -c '00:e0:4c:xx:xx:xx' "$WORK/out")" 1
check "status --mask-mac: hides the device octets" "$(grep -c '68:00:01' "$WORK/out")" 0

cli status --bogus; status=$?
check "status: rejects unknown options" "$status" 1

# --- recovery ---
arm 7
cli run; cli run; cli run
check "stale link: adapter re-enumerated once" "$(calls)" 1
check "stale link: helper gets the adapter's USB ID" "$(cat "$WORK/reenumerate_calls")" "0x0bda 0x8153"
check "stale link: link recovered" "$(cat "$WORK/state/last_state")" active
check "stale link: recovery counted" "$(cat "$WORK/state/recoveries")" 1

arm 0
cli run; cli run; cli run
check "link really down: no re-enumeration" "$(calls)" 0
check "link really down: no attempt spent" "$(cat "$WORK/state/attempts")" 0

arm 7
echo 200 > "$WORK/waketime"
cli run
check "after wake: recovers on the first failed check" "$(calls)" 1

arm 7
cli run
check "no wake: waits for the failure threshold" "$(calls)" 0

arm 7
/bin/sh -c "sed -i '' '/^IOREG_BIN=/d' '$WORK/conf'; echo 'IOREG_BIN=$FAKES/route' >> '$WORK/conf'"
cli run; cli run; cli run
check "adapter unplugged: no re-enumeration" "$(calls)" 0
check "adapter unplugged: state says so" "$(cat "$WORK/state/last_state")" usb_absent

if [ "$failures" -ne 0 ]; then echo "$failures test(s) failed."; exit 1; fi
echo "All tests passed."
