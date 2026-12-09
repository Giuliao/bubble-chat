#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product BubleChat
bin=$(swift build -c release --show-bin-path)
app=dist/BubleChat.app
mkdir -p "$app/Contents/MacOS"
# Replace the file rather than truncating the executable of a running instance.
staged=$(mktemp "$app/Contents/MacOS/.BubleChat.XXXXXX")
trap 'rm -f "$staged"' EXIT
cp "$bin/BubleChat" "$staged"
chmod 755 "$staged"
mv -f "$staged" "$app/Contents/MacOS/BubleChat"
trap - EXIT
cp scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
printf '已构建：%s/%s\n' "$PWD" "$app"
