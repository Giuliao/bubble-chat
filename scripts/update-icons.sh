#!/bin/sh
# Refresh runtime assets from the two approved source images.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for suffix in '' Warm; do
  iconset="$work/BubbleChat$suffix.iconset"
  mkdir "$iconset"
  swift scripts/render-icon.swift "Assets/BubbleArtwork$suffix.png" "$iconset"
  iconutil -c icns "$iconset" -o "$work/BubbleChat$suffix.icns"
done
cp "$work/BubbleChat.icns" "$work/BubbleChatWarm.icns" Sources/BubbleChat/Resources/
cp "$work/BubbleChat.iconset/icon_32x32@2x.png" spec/public/bubble-chat-icon.png
