#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Repair.XXXXXXXX)
is_fixture() {
  [[ "$root" == /private/tmp/AgentPort-Repair.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]
}
is_fixture || exit 1
trap 'if is_fixture; then rm -rf -- "${root:?}"; fi' EXIT
engine="${1:-.}"
parts=("$engine"/src/{Archive,Engine,Versions}.swift)
if [[ -f "$engine/src/Inventory.swift" ]]; then parts+=("$engine/src/Inventory.swift"); fi
swiftc -DTEST_FIXTURES -swift-version 5 -target "$(uname -m)-apple-macosx13.0" "${parts[@]}" src/PathRepair.swift tests/RepairChecks.swift -o "$root/Checks"
mkdir "$root/home" "$root/tmp"
profile="$PWD/tests/isolated.sb"
echo "Repair test root: $root"
(
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
    /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Checks" "$root"
)
