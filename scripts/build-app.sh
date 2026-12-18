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

# TCC (Accessibility, Microphone, Screen Recording) pins a grant to the code
# requirement of the binary. An ad-hoc signature derives that requirement from
# the build's cdhash, so every rebuild silently revokes existing grants and the
# settings switch keeps pointing at a stale binary. Sign with a stable local
# identity instead: the requirement becomes identifier + certificate leaf, which
# does not change between builds.
sign_keychain=${BUBBLECHAT_SIGN_KEYCHAIN:-$HOME/.config/bubble-chat/signing/bubblechat-signing.keychain-db}
sign_identity=${BUBBLECHAT_SIGN_IDENTITY:-BubbleChat Local Signing}
sign_password_file=${BUBBLECHAT_SIGN_PASSWORD_FILE:-$HOME/.config/bubble-chat/signing/keychain-password}
if [ -f "$sign_keychain" ] && [ -f "$sign_password_file" ]; then
  security unlock-keychain -p "$(cat "$sign_password_file")" "$sign_keychain" >/dev/null
fi
if [ -f "$sign_keychain" ] && security find-identity -p codesigning "$sign_keychain" | grep -qF "\"$sign_identity\""; then
  codesign --force --keychain "$sign_keychain" --sign "$sign_identity" "$app"
else
  printf '%s\n' "警告：未找到本地签名身份（${sign_identity}），退回 ad-hoc 签名——重新构建会让辅助功能/麦克风等 TCC 授权失效。运行 sh scripts/make-signing-identity.sh 创建。" >&2
  codesign --force --sign - "$app"
fi
# In-place rebuilds otherwise leave the bundle directory timestamp unchanged.
touch "$app"
printf '已构建：%s/%s\n' "$PWD" "$app"
