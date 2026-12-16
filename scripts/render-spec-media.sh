#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
command -v img2webp >/dev/null 2>&1 || { printf '%s\n' '缺少 img2webp（Homebrew 的 webp 包），无法导出动图。' >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/bubble-spec-frames.XXXXXX")
trap 'rm -rf "$work"' EXIT
BUBBLE_SPEC_FRAMES="$work" sh scripts/test.sh --filter SpecMediaTests.renderBubbleRipple
set -- "$work"/*.png
[ "$#" -eq 37 ] || { printf '%s\n' '气泡帧数量不正确，保留现有动图。' >&2; exit 1; }
# Keep the final frame longer so readers can see the settled bubble.
last="$work/036.png"
# Play once and keep the full text on screen. The spec page offers manual replay.
set -- -loop 1 -lossless -d 40
for frame in "$work"/*.png; do
    [ "$frame" = "$last" ] && break
    set -- "$@" "$frame"
done
img2webp "$@" -d 700 "$last" -o "$work/bubble-ripple.webp"
[ -s "$work/bubble-ripple.webp" ]
cp "$work/bubble-ripple.webp" spec/assets/bubble-ripple.webp
