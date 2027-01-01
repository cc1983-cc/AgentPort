#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
root=$(mktemp -d /private/tmp/AgentPort-Lab.XXXXXXXX)
echo "Test root: $root"
trap 'if [[ "$root" == /private/tmp/AgentPort-Lab.???????? && ! -L "$root" ]]; then rm -rf -- "$root"; fi' EXIT
mkdir "$root/home" "$root/tmp"
ditto -x -k AgentPort-Mac.zip "$root/kit"
swiftc -O -DTEST_FIXTURES src/{Archive,Engine,Transfer,Versions,Delivery,Portable,Library,Inventory,LocalGuard,PathRepair}.swift tests/Checks.swift -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
run() (
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
  /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$@"
)
printf 'boundary' > build/boundary-probe
run /bin/sh -c 'if /usr/bin/wc -c < "$1" || (printf forbidden >> "$1"); then exit 1; fi; echo "PASS isolation canary: read and write denied"' sh "$PWD/build/boundary-probe"
for old in "$@"; do
  extras=()
  case "$old" in
    *1.95) version=1.95; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery,Inventory,LocalGuard}.swift) ;;
    *1.94) version=1.94; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery,Inventory,LocalGuard}.swift) ;;
    *1.93) version=1.93; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery,Inventory,LocalGuard}.swift) ;;
    *1.92) version=1.92; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery,Inventory,LocalGuard}.swift) ;;
    *1.91) version=1.91; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery}.swift) ;;
    *1.9) version=1.9; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery}.swift) ;;
    *1.8*) version=1.8; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery}.swift) ;;
    *1.7*) version=1.7; flags=(-DOLD11 -DOLD17 -DTEST_FIXTURES); extras=("$old"/src/{Versions,Portable,Delivery}.swift) ;;
    *1.6*) version=1.6; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old/src/Versions.swift") ;;
    *1.5*) version=1.5; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old/src/Versions.swift") ;;
    *1.3*) version=1.3; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old/src/Versions.swift") ;;
    *1.2*) version=1.2; flags=(-DOLD11 -DTEST_FIXTURES); extras=("$old/src/Versions.swift") ;;
    *1.1*) version=1.1; flags=(-DOLD11) ;;
    *) version=1.0; flags=(-DOLD10) ;;
  esac
  mkdir "$root/$version"
  swiftc -O "${flags[@]}" "$old"/src/{Archive,Engine,Transfer}.swift ${extras[@]+"${extras[@]}"} tests/Legacy.swift -o "$root/$version/Legacy"
  run "$root/$version/Legacy" "$root/$version"
done
run "$root/Checks" "$root/kit/AgentPort.app" "$root"
