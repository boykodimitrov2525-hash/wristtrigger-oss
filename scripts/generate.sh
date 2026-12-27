#!/bin/bash
# actool needs a real catalog directory. Only the generated PNG is linked.
set -euo pipefail

if [[ $# != 1 || ! -d "$1" || ! -w "$1" ]]; then
    echo 'Usage: scripts/generate.sh "/path/to/existing/writable/asset-folder"' >&2
    exit 2
fi
root="$(cd -P "$(dirname "$0")/.." && pwd)"
assets="$(cd -P "$1" && pwd)"
case "$assets/" in
    "$root/"*) echo 'Choose an asset folder outside the source checkout.' >&2; exit 2 ;;
esac
cd "$root"
link="$root/WatchApp/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
if [[ -e "$link" && ! -L "$link" ]]; then
    echo "Expected a generated symlink at $link. Move the existing file before continuing." >&2
    exit 1
fi
xcrun --sdk watchsimulator --show-sdk-path >/dev/null || {
    echo 'Select full Xcode with the watchOS platform installed.' >&2
    exit 1
}

catalog="$assets/WristTrigger.xcassets"
icons="$catalog/AppIcon.appiconset"
for item in "$catalog" "$icons" "$catalog/Contents.json" "$icons/Contents.json" "$icons/AppIcon.png"; do
    if [[ -L "$item" ]]; then
        echo "Choose a dedicated asset folder without symlinks: $item" >&2
        exit 1
    fi
done
mkdir -p "$icons"
cp WatchApp/Assets.xcassets/Contents.json "$catalog/"
cp WatchApp/Assets.xcassets/AppIcon.appiconset/Contents.json "$icons/"
swift run -q TriggerUIRender --icon shutter "$icons/AppIcon.png"
test -s "$icons/AppIcon.png"
ln -sfh "$icons/AppIcon.png" "$link"
echo "Icon ready. Open WristTrigger.xcodeproj."
