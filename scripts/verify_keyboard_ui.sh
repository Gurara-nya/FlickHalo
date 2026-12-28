#!/bin/bash
# Run from a logged-in macOS desktop. The short window check sends no system events.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c debug --target FlickHaloKit
bin="$(swift build -c debug --show-bin-path)"
temp="$(mktemp -d)"
trap 'rm -r -- "$temp"' EXIT
# SwiftPM supports both the Swift Build and native build layouts.
if [[ -f "$bin/FlickHaloKit.o" ]]; then
    modules="$bin"
    map="$PWD/.build/out/Intermediates.noindex/GeneratedModuleMaps/CRime.modulemap"
    objects=("$bin/FlickHaloKit.o" "$bin/CRime.o")
else
    modules="$bin/Modules"
    map="$bin/CRime.build/module.modulemap"
    objects=("$bin"/FlickHaloKit.build/*.swift.o "$bin"/CRime.build/*.c.o)
fi
swiftc -parse-as-library -package-name FlickHalo -I "$modules" -Xcc "-fmodule-map-file=$map" \
    scripts/VerifyKeyboardUI.swift "${objects[@]}" -o "$temp/check"
"$temp/check" "$@"
