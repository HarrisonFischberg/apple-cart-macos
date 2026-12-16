#!/bin/bash
# Run anywhere inside the checkout. Optional argument is an older checkout for comparison.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
temp=$(mktemp -d)
trap 'rm -f "$temp/history" "$temp/panel"; rmdir "$temp"' EXIT
probe_history() {
    local modules="$1"
    shift
    swiftc -O -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 "$@" \
        -I "$modules" "$modules/Core.o" "$here/BackgroundProbe.swift" -o "$temp/history"
    for run in 1 2 3; do "$temp/history"; done
}
if [[ $# -gt 0 ]]; then
    baseline="$1/Packages/AppleCartKit"
    swift build --package-path "$baseline" -c release --target Core
    echo "Earlier build"
    probe_history "$(swift build --package-path "$baseline" -c release --show-bin-path)"
fi
package="$here/../Packages/AppleCartKit"
swift build --package-path "$package" -c release --target UI
out=$(swift build --package-path "$package" -c release --show-bin-path)
echo "Current build"
probe_history "$out" -D BACKGROUND
swiftc -O -parse-as-library -swift-version 6 -target arm64-apple-macos26.0 -I "$out" \
    "$out/Core.o" "$out/UI.o" "$here/PanelProbe.swift" -o "$temp/panel"
"$temp/panel"
