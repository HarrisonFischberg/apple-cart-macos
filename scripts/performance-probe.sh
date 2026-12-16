#!/bin/bash
# Synthetic inputs only. Pass a checkout path to compare another revision.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
package="${1:-$here/..}/Packages/AppleCartKit"
swift build --package-path "$package" -c release --target Core
out=$(swift build --package-path "$package" -c release --show-bin-path)
temp=$(mktemp -d)
trap 'rm -f "$temp/probe"; rmdir "$temp"' EXIT
swiftc -O -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 -I "$out" "$out/Core.o" "$here/PerformanceProbe.swift" -o "$temp/probe"
"$temp/probe"
