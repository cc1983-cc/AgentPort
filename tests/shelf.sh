#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Shelf.XXXXXXXX)
is_fixture() {
  [[ "$root" == /private/tmp/AgentPort-Shelf.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]
}
is_fixture || exit 1
trap 'if is_fixture; then rm -rf -- "${root:?}"; fi' EXIT
echo "Shelf test root: $root"
mkdir "$root/home" "$root/tmp" "$root/AgentPort.app"
bash tests/zstd.sh "$(uname -m)" "$root/zstd.a"
swiftc -DPORT_ZSTD -DTEST_FIXTURES -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  src/{Archive,Engine,Transfer,Versions,Delivery,Portable,Merge,Inventory,LocalGuard,Transcript,PluginShelf,WorkBuddy,Shelf,Extract}.swift "$root/zstd.a" tests/ShelfChecks.swift -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
(
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
    /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Checks" "$root"
)
