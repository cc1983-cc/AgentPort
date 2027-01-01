#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /private/tmp/AgentPort-Guard.XXXXXXXX)
is_fixture() {
  [[ "$root" == /private/tmp/AgentPort-Guard.???????? && ! -L "$root" && "$(cd "$root" && pwd -P)" == "$root" ]]
}
is_fixture || exit 1
trap 'if is_fixture; then rm -rf -- "${root:?}"; fi' EXIT
echo "Consent test root: $root"
mkdir "$root/home" "$root/tmp"
if [[ "${1:-}" == "../AgentPort-1.91" ]]; then
  inputs=(-DGUARD_OLD_ENGINE ../AgentPort-1.91/src/{Archive,Engine,Versions,Delivery,Portable}.swift)
else
  inputs=(src/{Archive,Engine,Versions,Delivery,Portable,Inventory}.swift)
fi
swiftc -DTEST_FIXTURES -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
    "${inputs[@]}" src/{Transfer,LocalGuard}.swift tests/GuardChecks.swift -o "$root/Checks"
profile="$PWD/tests/isolated.sb"
(
  cd "$root"
  env -i PATH=/usr/bin:/bin HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home" \
   /usr/bin/sandbox-exec -D REAL_HOME="$HOME" -D TEST_ROOT="$root" -f "$profile" "$root/Checks" "$root"
)
