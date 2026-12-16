#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if ! xcodebuild -version >/dev/null 2>&1; then
  printf '%s\n' 'UI 测试需要完整 Xcode（Command Line Tools 不够）；已安装时可用 DEVELOPER_DIR 指定。' >&2
  exit 1
fi
if ! command -v xcodegen >/dev/null 2>&1; then
  printf '%s\n' '本机没有 XcodeGen；请先安装 2.41.0 或更新版本（例如 brew install xcodegen）。' >&2
  exit 1
fi
xcodegen generate --spec UITests.yml
work="$PWD/.build/ui-tests"
mkdir -p "$work"
# xcodebuild requires a result bundle path that does not exist yet.
run=$(mktemp -d "$work/run.XXXXXX")
exec xcodebuild test -project BubbleChatUI.xcodeproj -scheme BubbleChatUI \
  -destination 'platform=macOS' -derivedDataPath "$work/derived-data" \
  -resultBundlePath "$run/results.xcresult" -parallel-testing-enabled NO "$@"
