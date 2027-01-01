#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Portable.XXXXXXXX)
is_fixture() {
  [[ "$root" == /private/tmp/AgentPort-Portable.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]
}
is_fixture || exit 1
trap 'if is_fixture; then rm -rf -- "${root:?}"; fi' EXIT
profile="$PWD/tests/isolated.sb"
for mode in PORTABLE_STANDARD PORTABLE_FORCE_ZIP64; do
  folder="$root/$mode"
  mkdir -p "$folder"/{home,tmp}
  swiftc -D"$mode" -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
      src/{Archive,Engine,Versions,Portable,Inventory}.swift tests/PortableChecks.swift -o "$folder/Checks"
  echo "Checking $mode in $folder"
  (
    cd "$folder"
    env -i PATH=/usr/bin:/bin HOME="$folder/home" TMPDIR="$folder/tmp" CFFIXED_USER_HOME="$folder/home" \
      /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" /bin/bash -ec '
        ./Checks "$PWD"
        /usr/bin/ditto -x -k 样本.zip extracted
        test -x extracted/AgentPort.app/Contents/MacOS/AgentPort
        cmp kit/0-测试.aport extracted/0-测试.aport
        cmp kit/使用说明.txt extracted/使用说明.txt
        echo "PASS macOS ditto: executable mode, UTF-8 paths, encrypted payload"
      '
  )
done
