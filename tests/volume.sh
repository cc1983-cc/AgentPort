#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Volume.XXXXXXXX)
safe(){ [[ "$root" == /private/tmp/AgentPort-Volume.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]; }
safe || exit 1
trap 'if safe; then rm -rf -- "${root:?}"; fi' EXIT
profile="$PWD/tests/isolated.sb"
run(){ (cd "$root/$1"; env -i PATH=/usr/bin:/bin HOME="$PWD/home" TMPDIR="$PWD/tmp" CFFIXED_USER_HOME="$PWD/home" sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$2"); }
compile(){
  local dir="$1" out="$2";shift 2
  swiftc -O -DTEST_FIXTURES "$dir"/src/{Archive,Engine,Versions,Portable,Delivery,Transfer,Inventory,LocalGuard}.swift "$@" tests/Volume.swift -o "$root/$out"
}
compile . reader src/{Merge,Library}.swift
for version in 1.92 1.93; do
  echo "Testing large $version ZIP"
  mkdir -p "$root/$version"/{home,tmp}
  flags=(-DWRITE_OLD);if [[ $version == 1.93 ]];then flags+=(-DMIXED);fi
  compile "../AgentPort-$version" writer "${flags[@]}"
  run "$version" "$root/writer"
  run "$version" "$root/reader"
done
