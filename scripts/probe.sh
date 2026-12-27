#!/bin/bash
# Test the camera protocol from the Mac with the same TriggerKit code the watch uses.
# Usage: scripts/probe.sh pair | status | shoot | hold <s> | focus | timer | video <s> --confirm-stopped | forget
# The first run asks for Bluetooth permission (System Settings > Privacy & Security > Bluetooth).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/build/TriggerProbe.app"

cd "$root"
swift build -c release --product TriggerProbe >/dev/null
bin="$(swift build -c release --show-bin-path)/TriggerProbe"

# Signing the same binary again gives the same ad hoc identity, so the Bluetooth
# permission lasts until the code changes.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/TriggerProbe"
cp "$root/Tools/Probe/Info.plist" "$app/Contents/Info.plist"
codesign --force --sign - "$app" >/dev/null 2>&1

log="$(mktemp -t trigger-probe)"
trap 'rm -f "$log"' EXIT
# open gives the probe its own app identity, so macOS can show the Bluetooth prompt.
open -W -n --stdout "$log" --stderr "$log" "$app" --args "$@"
cat "$log"
grep -q "^RESULT: ok" "$log"
