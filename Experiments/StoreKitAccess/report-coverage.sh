#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
products=$(swift build --disable-automatic-resolution --show-bin-path)
objects=()
for bundle in "$products"/*.xctest; do
    name=$(basename "$bundle" .xctest)
    objects+=(-object "$bundle/Contents/MacOS/$name")
done

sources=(
    "$PWD/Sources/StoreKitAccess/PurchaseRoute.swift"
    "$PWD/Sources/StoreKitAccess/EntitlementLedger.swift"
    "$PWD/Sources/StoreKitAccess/LedgerSnapshotStore.swift"
)
inputs=("${objects[@]}" "-instr-profile=$products/codecov/default.profdata" --sources "${sources[@]}")
xcrun llvm-cov report "${inputs[@]}"

# Count each executable source line once, even when Swift maps several closures to it.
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
        percentage = 100 * hits / total
        printf "Distinct executable Swift lines: %d/%d (%.2f%%)\n", hits, total, percentage
        if (percentage < 90) exit 1
    }
'
