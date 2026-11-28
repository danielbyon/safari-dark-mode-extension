#!/usr/bin/env bash
# Build generated wrappers without provisioning or installing either application.
set -euo pipefail
cd "$(dirname "$0")/.."
probe_root="$(pwd -P)"
packager="$(xcrun --find safari-web-extension-packager 2>/dev/null || xcrun --find safari-web-extension-converter)"
platforms=(macOS iOS)
app_name=SafariCapabilities
packager_flags=(--no-open --no-prompt)
case "${1:-dynamic}" in
    dynamic) variants=(mv2 mv3); build_script=build ;;
    ordered-preflight) variants=(mv2-ordered-preflight mv3-ordered-preflight); build_script=build:ordered ;;
    control-access|umd-access) variants=("mv3-$1"); platforms=(macOS); build_script="build:$1" ;;
    marker-only)
        variants=(mv3-marker-only); platforms=(macOS); build_script=build:marker-only
        app_name=mv3-marker-only; packager_flags+=(--macos-only) ;;
    *) echo "Expected dynamic, control-access, umd-access, marker-only or ordered-preflight" >&2; exit 1 ;;
esac
for variant in "${variants[@]}"; do
    variant_root="$probe_root/.build/$variant"
    resources="$variant_root/extension"
    [[ -f "$resources/manifest.json" ]] || { echo "Run npm run $build_script first" >&2; exit 1; }
    # A fresh generation avoids accepting stale target settings from a previous Xcode.
    generated="$variant_root/wrapper"
    rm -rf "$generated"
    "$packager" "$resources" --project-location "$generated" --app-name "$app_name" \
        --bundle-identifier "org.example.SafariCapabilities.$variant" --swift --copy-resources "${packager_flags[@]}"
    project="$(find "$generated" -name '*.xcodeproj' -print -quit)"
    [[ -n "$project" ]] || { echo "Packager produced no Xcode project" >&2; exit 1; }
    schemes="$(xcodebuild -list -json -project "$project")"
    for platform in "${platforms[@]}"; do
        # Apple generates one containing-app scheme per platform plus extension schemes.
        if [[ "$variant" == mv3-marker-only ]]; then
            scheme="$app_name"
            python3 -c 'import json, sys
names = json.load(sys.stdin).get("project", {}).get("schemes", [])
if sys.argv[1] not in names:
    sys.exit(f"Missing marker app scheme {sys.argv[1]!r}. Available schemes: {names}")' "$scheme" <<<"$schemes"
        else
            scheme="$(python3 -c 'import json,sys; names=json.load(sys.stdin)["project"]["schemes"]; hits=[s for s in names if s.endswith("("+sys.argv[1]+")") and "Extension" not in s]; assert len(hits)==1, names; print(hits[0])' "$platform" <<<"$schemes")"
        fi
        destination="generic/platform=macOS"
        if [[ "$platform" == iOS ]]; then destination="generic/platform=iOS Simulator"; fi
        xcodebuild -project "$project" -scheme "$scheme" -configuration Debug \
            -destination "$destination" -derivedDataPath "$variant_root/DerivedData" \
            CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
        products="$variant_root/DerivedData/Build/Products"
        if [[ "$platform" == macOS ]]; then
            app="$products/Debug/$app_name.app/Contents"
            extension="$app/PlugIns/$app_name Extension.appex/Contents"
            packaged="$extension/Resources"
        else
            app="$products/Debug-iphonesimulator/SafariCapabilities.app"
            extension="$app/PlugIns/SafariCapabilities Extension.appex"
            packaged="$extension"
        fi
        bundle_id="org.example.SafariCapabilities.$variant"
        [[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == "$bundle_id" ]]
        [[ "$(plutil -extract CFBundleIdentifier raw "$extension/Info.plist")" == "$bundle_id.Extension" ]]
        if [[ "$variant" == mv3-marker-only ]]; then
            node scripts/marker-only.mjs verify "$variant_root" "$packaged"
            [[ -x "$app/MacOS/$app_name" && -x "$extension/MacOS/$app_name Extension" ]]
            echo "Native wrapper files (SHA-256, paths relative to the app):"
            (
                cd "$app/.."
                find -s Contents/MacOS "Contents/PlugIns/$app_name Extension.appex/Contents/MacOS" \
                    -type f -exec shasum -a 256 {} +
            )
        else
            node scripts/verify-wrapper.mjs "$variant" "$variant_root" "$packaged"
        fi
    done
done
