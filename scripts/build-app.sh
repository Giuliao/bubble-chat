#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product BubleChat
bin=$(swift build -c release --show-bin-path)
app=${1:-dist/BubleChat.app}
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Compile the same master artwork to all conventional Finder/Dock resolutions before signing.
icon_tmp=$(mktemp -d)
trap 'rm -rf "$icon_tmp"' EXIT
mkdir "$icon_tmp/BubleChat.iconset"
swift scripts/render-icon.swift Assets/BubbleArtwork.png "$icon_tmp/BubleChat.iconset"
iconutil -c icns "$icon_tmp/BubleChat.iconset" -o "$icon_tmp/BubleChat.icns"
cp "$icon_tmp/BubleChat.icns" "$app/Contents/Resources/BubleChat.icns"
cp Sources/ChatCore/Resources/buble-session.ts "$app/Contents/Resources/buble-session.ts"
cp Sources/ChatCore/Resources/buble-dsh.mjs "$app/Contents/Resources/buble-dsh.mjs"
rm -rf "$icon_tmp"
trap - EXIT
# Replace the file rather than truncating the executable of a running instance.
staged=$(mktemp "$app/Contents/MacOS/.BubleChat.XXXXXX")
trap 'rm -f "$staged"' EXIT
cp "$bin/BubleChat" "$staged"
chmod 755 "$staged"
mv -f "$staged" "$app/Contents/MacOS/BubleChat"
trap - EXIT
cp scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
# In-place rebuilds otherwise leave the bundle directory timestamp unchanged.
touch "$app"
printf '已构建：%s/%s\n' "$PWD" "$app"
