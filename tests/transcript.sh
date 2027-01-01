#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Chat.XXXXXXXX)
is_fixture() { [[ "$root" == /private/tmp/AgentPort-Chat.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]; }
is_fixture || exit 1
trap 'if is_fixture; then rm -rf -- "${root:?}"; fi' EXIT
mkdir "$root/home" "$root/tmp"
arch=$(uname -m)
bash tests/zstd.sh "$arch" "$root/zstd.a"
swiftc -O -DPORT_ZSTD -swift-version 5 -target "$arch-apple-macosx13.0" src/Transcript.swift tests/TranscriptChecks.swift "$root/zstd.a" -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
(
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
  /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Checks" "$root"
)
