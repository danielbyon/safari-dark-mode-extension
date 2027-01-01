# Dark Mode for Safari

Open `DarkModeSafari.xcodeproj` and select `DarkModeSafari-iOS` for iPhone
or iPad, or `DarkModeSafari-macOS` for native macOS. The minimum versions
are iOS and iPadOS 17 and macOS 14. The project uses Swift 6 and the local
package requires Swift tools 6.4. CI uses Xcode 27.2.

## 1. Where changes belong

Both apps compile the same SwiftUI scene. `AppView` uses an adaptive
`NavigationSplitView`. Each window keeps its own navigation selection, while
all windows share the app-scope `PauseEverywhereSession` and TCA store for
device activation and Pause Everywhere. Keep presentation and behavior in
AppFeature. Keep the local package independent of the containing apps.

The app reads both device settings from one committed store snapshot. Every
write returns the full snapshot from its commit, and each conflict triggers one
full readback. The app publishes Pause Everywhere and activation together from
that revision, so a change to the other field is visible without combining
values from separate reads. Each edit uses the displayed revision and device
incarnation. If the device record is missing, both controls fail closed.
If activation is malformed, its control is unavailable while a valid Pause
Everywhere snapshot remains editable at the same revision. If Pause Everywhere
is malformed, activation edits are unavailable because the shared edit base
cannot be validated.
An explicit retry refreshes both fields together. An absent activation
stays implicit until the user chooses a mode. A saved Schedule remains a
separate mode and is preserved until the user chooses a different one. Feature
strings live in the package's `Localizable.xcstrings` catalog. Settings remain
available when purchase access is unknown and do not report live website state.

Each app depends on and embeds its platform's SafariWebExtension target.
Both extension targets compile the same handler and copy the same manifest.
The manifest requests `nativeMessaging` and `storage` and registers a
background worker and popup. The handler reads Pause Everywhere and the
committed preferences for one website. It reports rendering access as
unavailable until a native authority is supplied.

Safari must supply a unique document UUID for each connected frame. The
worker uses a separate ID for each port. If a replacement lacks a valid
document UUID or repeats a live one, the worker disconnects that frame.
Replacing the top document also retires its children. The popup can still
show saved settings and Pause Everywhere without a connected page.

The worker accepts saves only from the packaged popup and checks the active
tab, permission and connected document. It binds a host edit to that site's
canonical hostname. The native `savePopup` operation accepts only host
activation and brightness or global brightness. An explicit null removes
an override. Private saves persist outside Private Browsing, so the popup
explains this before saving. Drafts and temporary choices stay out of SQLite.

Each attempt gets a new request ID. An uncertain result keeps the same
operation ID and payload for retry. A confirmed conflict leaves the draft
available for a new save after the popup refreshes. The receipt establishes
what committed. A separate read checks the current settings, which may have
changed again. Neither response confirms the page's appearance.

WebsiteRenderer stays a separate JavaScript build. Experiments provide
regression controls and are excluded from the production graph.

Edit shared build settings in Configuration/Shared.xcconfig and platform
settings in the corresponding platform file. The bundle identifiers are
local placeholders. Debug uses the `.debug` app identifier suffix, and each
embedded extension appends `.Extension` to its containing app identifier.
Release retains the shared placeholder identifier. This keeps local Debug
installs distinct while leaving the production identity to be selected before
distribution. In Debug, the app and extension share an App Group. The app
creates and migrates the SQLite database and saves preferences. The
extension uses read-only connections for queries. SQLite may update WAL
sidecars during a read. Before a popup save, the extension checks the app's
schema and singleton records read-only and checks them again inside the
write transaction. If the database disappears between opens, GRDB can
create an empty file. The extension rejects it without creating tables or
running migrations. Release has no configured group, so shared preferences
are unavailable.

Keep product membership and embedding in the Xcode project. Coordinate
changes to those files with the package and browser maintainers before
adding dependencies or generated resources.

## 2. Local checks

From the checkout root, run the following commands in Bash.

```bash
set -eo pipefail
q="$PWD/.build/qualification"
mkdir -p "$q/tmp"
export TMPDIR="$q/tmp/"
args=(--package-path Packages/DarkModeSafari --scratch-path "$q/swiftpm/scratch"
      --cache-path "$q/swiftpm/cache" --disable-automatic-resolution)
swift build "${args[@]}"
swift test "${args[@]}" --enable-code-coverage
Scripts/swift-tools.sh bootstrap
Scripts/swift-tools.sh lint
```

For unsigned builds, use the following example with a separate DerivedData
directory for each destination and configuration.

```bash
xcodebuild build -project DarkModeSafari.xcodeproj -scheme DarkModeSafari-iOS \
  -destination 'generic/platform=iOS Simulator' -configuration Debug \
  -derivedDataPath "$q/derived-data/simulator-Debug" \
  -clonedSourcePackagesDirPath "$q/xcode-packages" -packageCachePath "$q/xcode-cache" \
  -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO
```

Use `platform=iOS Simulator,id=<UDID>` for each selected iPhone and iPad,
`generic/platform=iOS` for devices and `platform=macOS` with the macOS
scheme for Mac builds. Check Debug and Release. The shown command skips
macro validation. Direct builds started in Xcode use Xcode’s normal
verification; approve only reviewed macro versions if prompted. Automatic
package resolution stays disabled, so the command uses the locked dependency
versions. Automated builds use the same command-scoped override. Review
macro source changes and both lockfiles before accepting dependency updates.

For renderer regressions with an in-checkout temporary directory, set
`GIT_CEILING_DIRECTORIES="$q/tmp"` for the renderer build. This prevents
Git in extracted upstream sources from discovering the parent checkout
and skipping patches. Compare the resolver digest after coverage with the
rebuilt file before running native preference controls.

## 3. Continuous integration

The Application workflow runs the package tests and checks the Debug
macOS and universal iOS Simulator bundles on pull requests and main pushes.
The existing Swift lint job covers both hosts and the package sources and
tests. Keep SwiftPM and Xcode pins aligned and update the
[dependency notices](../legal/application-dependencies.md) with them.

Unsigned builds check compilation, embedding and metadata. Safari activation,
minimum-version runtime tests, signing and distribution require separate
qualification.
