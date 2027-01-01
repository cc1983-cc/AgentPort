#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
root=$(mktemp -d /private/tmp/AgentPort-Lab.XXXXXXXX)
echo "Test root: $root"
trap 'if [[ "$root" == /private/tmp/AgentPort-Lab.???????? && ! -L "$root" ]]; then rm -rf -- "$root"; fi' EXIT
mkdir "$root/home" "$root/tmp"
ditto -x -k AgentPort-Mac.zip "$root/kit"
swiftc -O src/{Archive,Engine,Transfer}.swift tests/Checks.swift -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
run() (
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
  /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$@"
)
printf 'boundary' > build/boundary-probe
run /bin/sh -c 'if /usr/bin/wc -c < "$1" || (printf forbidden >> "$1"); then exit 1; fi; echo "PASS isolation canary: read and write denied"' sh "$PWD/build/boundary-probe"
if [[ -n "${1:-}" ]]; then
  swiftc -O "$1"/src/{Archive,Engine,Transfer}.swift tests/Legacy.swift -o "$root/Legacy"
  run "$root/Legacy" "$root"
fi
run "$root/Checks" "$root/kit/AgentPort.app" "$root"
