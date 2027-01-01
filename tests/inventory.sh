#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Inventory.XXXXXXXX)
is_fixture() {
  [[ "$root" == /private/tmp/AgentPort-Inventory.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]
}
is_fixture || exit 1
trap 'if is_fixture; then rm -rf -- "${root:?}"; fi' EXIT
mkdir "$root/home" "$root/tmp"
base=${1:-.}
swiftc -DTEST_FIXTURES -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
    "$base"/src/{Archive,Engine,Versions}.swift src/Inventory.swift tests/InventoryChecks.swift -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
(
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
    /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Checks" "$root"
)
