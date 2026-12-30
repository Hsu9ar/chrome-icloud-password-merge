#!/bin/zsh
# 构建、测试并签名。全程离线，不下载任何内容。
# 用法：./build.sh        构建 + 测试
#       ./build.sh test   只运行测试
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$PWD
OUT=$(mktemp -d "${TMPDIR:-/tmp}/pwmerge.XXXXXX")
trap 'rm -rf "$OUT"' EXIT

# macOS 27 SDK 的 SwiftUI 需要完整 Xcode 才能编译；只装命令行工具时改用 26 版 SDK
SDK=${SDKROOT:-}
if [[ -z $SDK ]]; then
  for v in 26.5 26 15.2; do
    p=/Library/Developer/CommandLineTools/SDKs/MacOSX$v.sdk
    [[ -d $p ]] && { SDK=$p; break }
  done
fi
FLAGS=(-O -swift-version 5 -target arm64-apple-macos15.0 ${SDK:+-sdk} ${SDK:+$SDK})

swiftc $FLAGS Core/*.swift Tests/main.swift -o "$OUT/tests" & T=$!
if [[ ${1:-} != test ]]; then
  swiftc $FLAGS -whole-module-optimization Core/*.swift App/*.swift -o "$OUT/PasswordMerge" & A=$!
  { swiftc $FLAGS Tools/MakeIcon.swift -o "$OUT/icon" && "$OUT/icon" "$OUT/AppIcon.iconset" && iconutil -c icns "$OUT/AppIcon.iconset" -o "$OUT/AppIcon.icns" } & I=$!
fi
wait $T
"$OUT/tests"
[[ ${1:-} == test ]] && exit 0
wait $A; wait $I

APP="$OUT/密码合并助手.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/zh-Hans.lproj"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$OUT/PasswordMerge" "$APP/Contents/MacOS/"
cp "$OUT/AppIcon.icns" "$APP/Contents/Resources/"
printf 'CFBundleDisplayName = "密码合并助手";\nCFBundleName = "密码合并助手";\n' > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
strip -x "$APP/Contents/MacOS/PasswordMerge"
codesign --force --sign - --options runtime --entitlements Resources/App.entitlements "$APP"
codesign --verify --strict "$APP"

DEST="$ROOT/../密码合并助手.app"
rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "\n已生成：${DEST:A}"
