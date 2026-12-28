#!/bin/sh
# Sign the exact ZIP being published, in a separate input directory for each arch.
set -eu
dir=$1 arch=$2 tag=$3 repo=$4
: "${SPARKLE_PRIVATE_ED_KEY:?Missing Sparkle update signing secret}"
case "$arch" in arm64|x86_64) ;; *) exit 1;; esac
archive="BubbleChat-${tag}-macOS-${arch}.zip"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$dir/$archive" "$work/$archive"
set -- .build/artifacts/*/Sparkle/bin/generate_appcast
[ "$#" -eq 1 ] && [ -x "$1" ] || exit 1
tools=${1%/*}
feed="$work/appcast-$arch.xml"
prefix="https://github.com/$repo/releases/download/$tag/"
printf '%s\n' "$SPARKLE_PRIVATE_ED_KEY" | "$tools/generate_appcast" --ed-key-file - \
  --maximum-deltas 0 --download-url-prefix "$prefix" -o "$feed" "$work"
# Fail closed even if generate_appcast merely warns about an archive/key it skipped.
signature=$(python3 - "$feed" "$prefix$archive" "$dir/$archive" "${tag#v}" <<'PY'
import os, sys, xml.etree.ElementTree as xml
feed, url, archive, version = sys.argv[1:]
ns = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
item, = xml.parse(feed).findall('./channel/item')
entry = item.find('enclosure')
if (item.findtext(ns+'shortVersionString') != version or entry.get('url') != url
        or int(entry.get('length')) != os.path.getsize(archive)):
    sys.exit('Update feed does not describe the release ZIP')
print(entry.attrib[ns+'edSignature'])
PY
)
printf '%s\n' "$SPARKLE_PRIVATE_ED_KEY" | "$tools/sign_update" --verify --ed-key-file - "$feed"
printf '%s\n' "$SPARKLE_PRIVATE_ED_KEY" | "$tools/sign_update" --verify --ed-key-file - "$dir/$archive" "$signature"
mv "$feed" "$dir/appcast-$arch.xml"
