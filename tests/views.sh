#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Views.XXXXXXXX)
echo "UI test root: $root"
trap 'if [[ "$root" == /private/tmp/AgentPort-Views.???????? && ! -L "$root" ]]; then rm -rf -- "$root"; fi' EXIT
mkdir "$root/home" "$root/tmp"
mkdir -p build/previews
ditto -x -k AgentPort-Mac.zip "$root/kit"
for name in 'DeepSeek Harness' WorkBuddy; do
  icon="/Applications/$name.app/Contents/Resources/icon.icns"
  if [[ -f "$icon" ]]; then
    mkdir -p "$root/Demo/Applications/$name.app/Contents/Resources"
    cp "$icon" "$root/Demo/Applications/$name.app/Contents/Resources/icon.icns"
  fi
done
bash tests/zstd.sh "$(uname -m)" "$root/zstd.a"
swiftc -DUI_TEST -DPORT_ZSTD -swift-version 5 -target "$(uname -m)-apple-macosx13.0" src/*.swift "$root/zstd.a" tests/Views.swift tests/ChromeChecks.swift -o "$root/Views"
profile="$PWD/tests/isolated.sb"
(
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
  /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Views" "$root" "$root/kit/AgentPort.app"
) || { cp "$root"/*.png build/previews/; exit 1; }
cp "$root"/*.png build/previews/
