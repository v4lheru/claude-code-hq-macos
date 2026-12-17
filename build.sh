#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# HQ_SIGN="Apple Development" signs with your own certificate, so Accessibility survives updates. Default: ad hoc.
sign="${HQ_SIGN:--}"
# The macOS 27 SDK in Apple's Command Line Tools has no SwiftUI macro plugin, so build with 26 when it is there.
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == */CommandLineTools && -d "$sdk" ]]; then export SDKROOT="$sdk"; fi
mkdir -p .build/HQ.iconset
work=$(mktemp -d "$PWD/.build/release.XXXXXXXX")
app="$work/Claude Code HQ.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res/Fallback"
compile_arch() {
    local arch="$1"
    /usr/bin/swiftc -swift-version 5 -target "$arch-apple-macosx14.0" -framework AppKit -framework SwiftUI \
        Source/{HQ,Design,Wall,CardGrid,FreezeWatch,Slim,Usage,Mark,WindowFitter,Login}.swift -o "$work/HQ-$arch"
    /usr/bin/swiftc -swift-version 5 -target "$arch-apple-macosx14.0" Source/Fallback/*.swift \
        -framework AppKit -framework SwiftUI -framework Combine -o "$work/hud-$arch"
}
compile_arch arm64 &
pid=$!
compile_arch x86_64
wait "$pid"
lipo -create "$work/HQ-arm64" "$work/HQ-x86_64" -output "$app/Contents/MacOS/ClaudeCodeHQ"
lipo -create "$work/hud-arm64" "$work/hud-x86_64" -output "$res/Fallback/hud"
/usr/bin/swiftc Source/Mark.swift Source/Icon.swift -o .build/Icon
.build/Icon "$PWD/.build/HQ.iconset"
/usr/bin/iconutil -c icns .build/HQ.iconset -o "$res/HQ.icns"
cp Source/Info.plist "$app/Contents/"
cp Resources/{bridge.py,telemetry.py,hq-hook,hq-status,configure.py} "$res/"
cp Resources/Fallback/hud-hook "$res/Fallback/"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign "$sign" --identifier dev.v4lheru.hud "$res/Fallback/hud"
/usr/bin/codesign --force --sign "$sign" --identifier dev.v4lheru.claudecodehq "$app"
/usr/bin/codesign --verify --deep --strict "$app"
target="$PWD/.build/Claude Code HQ.app"
if [[ -d "$target" ]]; then mv "$target" "$work/prior.app"; fi
mv "$app" "$target"
printf '%s\n' "$target"
