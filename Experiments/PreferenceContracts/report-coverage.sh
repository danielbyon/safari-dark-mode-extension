#!/usr/bin/env bash
set -euo pipefail

# SwiftPM may emit one XCTest bundle per target. Include every test binary and the separate writer.
cd "$(dirname "$0")"
products=$(swift build --disable-automatic-resolution --show-bin-path)
objects=()
for bundle in "$products"/*.xctest; do
    name=$(basename "$bundle" .xctest)
    objects+=(-object "$bundle/Contents/MacOS/$name")
done

inputs=("$products/PreferenceWriter" "${objects[@]}" -instr-profile="$products/codecov/default.profdata"
       --sources "$PWD"/Sources/*/*.swift)
xcrun llvm-cov report "${inputs[@]}"

# Swift closures can map several functions onto one source line. Count each file and line once.
xcrun llvm-cov export -format=lcov "${inputs[@]}" | awk '
    /^SF:/ { file = substr($0, 4) }
    /^DA:/ {
        split(substr($0, 4), fields, ",")
        line = file SUBSEP fields[1]
        if (!(line in covered)) total++
        if (fields[2] > 0 && !covered[line]) hits++
        covered[line] = covered[line] || fields[2] > 0
    }
    END {
        if (!total) exit 1
        printf "Distinct executable Swift lines: %d/%d (%.2f%%)\n", hits, total, 100 * hits / total
    }
'
