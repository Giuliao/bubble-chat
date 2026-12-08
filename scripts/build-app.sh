#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product BubleChat
bin=$(swift build -c release --show-bin-path)
app=dist/BubleChat.app
mkdir -p "$app/Contents/MacOS"
cp "$bin/BubleChat" "$app/Contents/MacOS/BubleChat"
cp scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
printf '已构建：%s/%s\n' "$PWD" "$app"
