#!/bin/bash
set -euo pipefail
case "${1:-}" in arm64|x86_64) ;; *) exit 2 ;; esac
[[ "${2:-}" == *.a && ! -L "$2" ]] || exit 2
source_dir=$(cd "$(dirname "$0")/../vendor/zstd" && pwd -P)
objects=$(mktemp -d /private/tmp/AgentPort-Zstd.XXXXXXXX)
valid() { [[ "$objects" == /private/tmp/AgentPort-Zstd.???????? && ! -L "$objects" && "$(cd "$objects" && pwd -P)" == "$objects" ]]; }
valid || exit 1
trap 'if valid; then rm -rf -- "${objects:?}"; fi' EXIT
for src in "$source_dir"/lib/{common,decompress}/*.c "$source_dir/port_decoder.c"; do
  xcrun clang -Os -std=c99 -target "$1-apple-macosx13.0" -fvisibility=hidden -DZSTD_DISABLE_ASM=1 -DZSTD_LEGACY_SUPPORT=0 \
    -I"$source_dir/lib" -I"$source_dir/lib/common" -c "$src" -o "$objects/$(basename "${src%.c}").o"
done
xcrun libtool -static -o "$2" "$objects"/*.o
