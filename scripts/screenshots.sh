#!/bin/bash
# Render the actual views offscreen. Only copy named images from this run.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build docs/images
work=$(mktemp -d "$PWD/.build/previews.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == */CommandLineTools && -d "$sdk" ]]; then export SDKROOT="$sdk"; fi
/usr/bin/swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -D PREVIEW \
    Source/{HQ,Design,Wall,CardGrid,FreezeWatch,Slim,Usage,Mark,WindowFitter,Login}.swift tests/Render.swift -o "$work/render"
/usr/bin/swiftc Source/Mark.swift Source/Icon.swift -o "$work/icon"
(
    cd "$work"
    mkdir .build
    ./render
    ./icon .build
)
cp "$work"/.build/{wall,slim-answer,agents}.png docs/images/
cp "$work/.build/icon_128x128@2x.png" docs/images/hq.png
