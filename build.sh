#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build release/AgentPort.app/Contents/{MacOS,Resources}
app=release/AgentPort.app
cp AgentPort-Art/{AgentPort.icns,AgentPort-Logo.png,AgentPort-Logo-Dark.png} "$app/Contents/Resources/"
cp Info.plist "$app/Contents/Info.plist"
cp 使用说明.txt "$app/Contents/Resources/"
cp 使用说明.txt release/
cp vendor/zstd/LICENSE "$app/Contents/Resources/Zstandard-LICENSE.txt"
for arch in arm64 x86_64; do
  bash tests/zstd.sh "$arch" "build/zstd-$arch.a"
  swiftc -O -whole-module-optimization -DPORT_ZSTD -swift-version 5 -target "$arch-apple-macosx13.0" src/*.swift "build/zstd-$arch.a" -o "build/$arch"
done
lipo -create build/arm64 build/x86_64 -output "$app/Contents/MacOS/AgentPort"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"
lipo -info "$app/Contents/MacOS/AgentPort"
ditto -c -k --norsrc release AgentPort-Mac.zip
unzip -t AgentPort-Mac.zip
