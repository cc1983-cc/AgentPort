#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx13.0" src/MigrationArt.swift tests/Movie.swift -o build/RenderMigration
build/RenderMigration build/AgentPort-1.91-60fps.mp4
