#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product BubbleChat
bin=$(swift build -c release --show-bin-path)
app=${1:-dist/BubbleChat.app}
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Compile the same master artwork to all conventional Finder/Dock resolutions before signing.
icon_tmp=$(mktemp -d)
trap 'rm -rf "$icon_tmp"' EXIT
mkdir "$icon_tmp/BubbleChat.iconset"
swift scripts/render-icon.swift Assets/BubbleArtwork.png "$icon_tmp/BubbleChat.iconset"
iconutil -c icns "$icon_tmp/BubbleChat.iconset" -o "$icon_tmp/BubbleChat.icns"
cp "$icon_tmp/BubbleChat.icns" "$app/Contents/Resources/BubbleChat.icns"
cp Sources/ChatCore/Resources/bubble-session.ts "$app/Contents/Resources/bubble-session.ts"
cp Sources/ChatCore/Resources/bubble-dsh.mjs "$app/Contents/Resources/bubble-dsh.mjs"
rm -rf "$icon_tmp"
trap - EXIT
# Replace the file rather than truncating the executable of a running instance.
staged=$(mktemp "$app/Contents/MacOS/.BubbleChat.XXXXXX")
trap 'rm -f "$staged"' EXIT
cp "$bin/BubbleChat" "$staged"
chmod 755 "$staged"
mv -f "$staged" "$app/Contents/MacOS/BubbleChat"
trap - EXIT
cp scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
# In-place rebuilds otherwise leave the bundle directory timestamp unchanged.
touch "$app"
printf '已构建：%s/%s\n' "$PWD" "$app"
