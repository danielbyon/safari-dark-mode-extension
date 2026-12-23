# Dark Mode for Safari

Open `DarkModeSafari.xcodeproj` and select `DarkModeSafari-iOS` for iPhone
or iPad, or `DarkModeSafari-macOS` for native macOS. The minimum versions
are iOS and iPadOS 17 and macOS 14. The project uses Swift 6 and the local
package requires Swift tools 6.4. CI uses Xcode 27.2.

## 1. Where changes belong

Both apps compile the same SwiftUI scene. Each window has its own AppView
and controls its own information panel. All windows share the app's
Pause Everywhere session and TCA store. Keep presentation and behavior in
AppFeature. Keep the local package independent of the containing apps.

Each app depends on and embeds its platform's SafariWebExtension target.
Both extension targets compile the same handler and copy the same manifest.
The manifest requests `nativeMessaging` and registers a background worker.
The worker reads Pause Everywhere at startup and on demand. The native
handler accepts only a device pause read or an access query. It rejects
mutations and reports access as unavailable until an authority is supplied.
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
extension opens a read-only connection to the same WAL database. SQLite
may update its WAL sidecars during a read. A missing or incompatible store
makes the read fail. Release has no configured group, so shared preferences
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
