#!/bin/sh
# End-to-end rehearsal of the release packaging/signing steps; never touch a real app or signing key.
set -eu
cd "$(dirname "$0")/.."
umask 077
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift - "$work" <<'SWIFT'
import CryptoKit
import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: root.appendingPathComponent("private"))
try key.publicKey.rawRepresentation.base64EncodedData().write(to: root.appendingPathComponent("public"))
SWIFT
export BUBBLECHAT_UPDATE_PUBLIC_KEY=$(tr -d '\n' < "$work/public")
export BUBBLECHAT_SIGN_KEYCHAIN="$work/no-keychain"
app="$work/BubbleChat.app"
sh scripts/build-app.sh "$app"
codesign --verify --deep --strict "$app"
arch=$(lipo -archs "$app/Contents/MacOS/BubbleChat")
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
repo=Giuliao/bubble-chat
test "$(plutil -extract SUFeedURL raw "$app/Contents/Info.plist")" = "https://github.com/$repo/releases/latest/download/appcast-$arch.xml"
archive="$work/BubbleChat-v$version-macOS-$arch.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
SPARKLE_PRIVATE_ED_KEY=$(tr -d '\n' < "$work/private") sh scripts/sign-update-feed.sh "$work" "$arch" "v$version" "$repo"
# Replacing the key must never silently produce a release that existing clients cannot verify.
if SPARKLE_PRIVATE_ED_KEY=$(openssl rand -base64 32) sh scripts/sign-update-feed.sh "$work" "$arch" "v$version" "$repo" > "$work/wrong-key.log" 2>&1; then
  printf '%s\n' '不匹配的私钥不应签出可发布清单。' >&2; exit 1
fi
printf '更新包、签名清单与错误密钥拒绝检查通过（%s）。\n' "$arch"
