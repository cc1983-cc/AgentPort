#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Mixed.XXXXXXXX)
valid(){ [[ "$root" == /private/tmp/AgentPort-Mixed.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]; }
valid || exit 1
trap 'if valid; then rm -rf -- "${root:?}"; fi' EXIT
mkdir "$root/home" "$root/tmp"
swiftc -O -DTEST_FIXTURES -swift-version 5 -target "$(uname -m)-apple-macosx13.0" src/{Archive,Engine,Versions,Inventory,Timing,Transfer,Delivery,Portable,LocalGuard,Merge,Library}.swift tests/Stress.swift -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
(
  cd "$root"
  env -i HOME="$root/home" PATH=/usr/bin:/bin TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Checks"
)
