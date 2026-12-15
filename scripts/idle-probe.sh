#!/bin/bash
# Run from any directory. Both variants use the same optimized code and simulated inputs.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
package="$here/../Packages/AppleCartKit"
swift build --package-path "$package" -c release --target UI
out=$(swift build --package-path "$package" -c release --show-bin-path)
modules="$out"
if [[ -e "$out/Modules/Core.swiftmodule" ]]; then modules="$out/Modules"; fi
swiftc -O -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 \
    -I "$modules" "$out/Core.o" "$out/UI.o" "$here/IdleProbe.swift" -o "$out/idle-probe"
for run in 1 2 3; do
    echo "Pass $run · retained dashboard"
    "$out/idle-probe"
    echo "Pass $run · detached dashboard"
    "$out/idle-probe" --detach
done
