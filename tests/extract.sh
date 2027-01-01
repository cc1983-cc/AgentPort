#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Extract.XXXXXXXX)
fixture() { [[ "$root" == /private/tmp/AgentPort-Extract.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]; }
fixture || exit 1
trap 'if fixture; then rm -rf -- "${root:?}"; fi' EXIT
echo "Extract test root: $root"
mkdir "$root/home" "$root/tmp"
swiftc -swift-version 5 -DTEST_FIXTURES -target "$(uname -m)-apple-macosx13.0" \
    src/{Archive,Engine,Transfer,Versions,Delivery,Portable,Merge,Inventory,LocalGuard,Extract,DocumentPreview}.swift tests/ExtractChecks.swift -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
(
    cd "$root"
    env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
        /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Checks" "$root"
)
