# Issue #9 OS support qualification record

**Owner amendments:** [approved deployment floors](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505352381); [approved transfer of the remaining T7 qualification obligations to Issue #12](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505329473).

**Assessment date:** 2026-12-07
**Documentation correction date:** 2026-12-08
**Task branch:** `codex/issue-9-minimum-os-support`
**Task worktree:** `/Users/daniel/.codex/worktrees/issue-9-minimum-os-support/safari-dark-mode-extension`
**Baseline:** `3dfe24ccf457139eb003873c86ecffd4a6130fd7`
**Policy:** release `2026.12.07`, source/policy/builder SHA `cf0537b14343b64f4080ff0c5c5b809ca64fd776`

## Result summary

| Evidence layer | Result | Meaning |
|---|---|---|
| L1: source, capability, and policy review | **COMPLETE** | Covers the approved T7 areas: extension APIs, rendering, authorization, native messaging and application APIs, StoreKit, persistence, iCloud, activation, Mac integration, and distribution. The owner-approved minimum deployment targets are iOS 17.0, iPadOS 17.0, and macOS 14.0. |
| L2: deterministic host checks and unsigned builds | **COMPLETE** | Preserved JavaScript checks, unsigned wrapper builds, and 16/13 feasibility cross-compiles passed. `NativePreferencesTests` passed 17/17 after building its missing generated Web fixture; `StoreKitAccessTests` exited successfully. |
| L3: candidate-floor Safari runtime | **NOT_RUN** | iOS 17.0 is offered in both installed Xcode catalogs but is not installed. No macOS 14 Safari environment is verified. The current host is macOS 27.2.1/Safari 27.2. The owner transferred all remaining L3 obligations to Issue #12. |
| L4: physical/empirical observations | **NOT_RUN** | The approved bounded workload and representative-hardware observations have not been run. The owner transferred all remaining L4 obligations to Issue #12. |
| Owner deployment-target approval | **APPROVED** | The owner approved iOS 17.0, iPadOS 17.0, and macOS 14.0 on 2026-12-07. This decision is separate from empirical qualification and did not change project build settings. |

## Environment and boundaries

Read-only inspection on 2026-12-07 found Xcode 27.2 (build 27B52) selected and Xcode 27.3 Beta 2 installed. In each Xcode's **Settings > Components > Add Platforms** catalog, iOS 17.0 was the oldest offered iOS simulator runtime. Both installed Xcode versions offer that runtime and support the approved iOS 17.0 target. The runtime is not installed; no download or installation was attempted. `simctl` lists installed iOS 27.0, 27.2, and 27.3 runtimes and no macOS simulator. Xcode 27.2 can target iOS 15–27 and macOS 12–27, while its supported Simulator range starts at iOS 17. Xcode 16.1's documented iOS 16.0 runtime remains a historical feasibility finding; it is no longer needed for the approved floor and is not installed. Apple lists Xcode 16.1 for macOS 14.5–15.x, outside this host's macOS 27.2.1. Xcode 14.3.1 is also absent; its included iOS SDK is 16.4, not the exact historical iOS 16.0 candidate. No iOS 17 runtime is installed, and no macOS 14 Safari environment is verified. [Apple Xcode system requirements](https://developer.apple.com/xcode/system-requirements/) · [Xcode 16.1 release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-16_1-release-notes/) · [Xcode 14.3.1 release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-14_3_1-release-notes)

UTM is installed and its saved-document directory contains three VM bundles. One bundle's metadata identifies macOS but records no guest version, so none is verified as macOS 14. Parallels and VMware are absent; the installed VirtualBox command wrapper points to a missing application. No VM was opened, booted, provisioned, or changed.

The Issue #3 and Issue #4 source copies and build products were created under `/tmp` or the system temporary directory. For the current `NativePreferencesTests` run, `npm ci` installed the package's locked Web dependencies and `npm run build` generated the resolver fixture under `Experiments/PreferenceContracts/Web`. No source or lockfile change was made. No signing, extension installation, actual Safari runtime, physical-device operation, VM provisioning, Apple Account change, or trust/network change occurred. The approved Issue #9 contract, as amended on 2026-12-07, and [Issue #8 protocol v1.0](../rendering-qualification/decision-log.md) remain controlling; numerical performance budgets are not part of this assessment.

The baseline contains experimental Swift packages and a StoreKitAccess host project, but no product application deployment-target setting. Their iOS 16/macOS 13 declarations describe the experimental package constraints only. The owner-approved 17/14 product floors are recorded here; no actual project deployment setting was changed.

### Read-only environment availability

| Environment | Observed state | Qualification value and limit |
|---|---|---|
| iOS/iPadOS 17 Simulator | Both installed Xcode catalogs offer iOS 17.0; no iOS 17 runtime is installed. | After a separately authorized download and installation, one simulator runtime can support iPhone and iPad functional L3 checks at the approved floor. It cannot establish physical-device or L4 observations. |
| macOS 14 Safari | No macOS Simulator exists. One saved UTM VM is labeled macOS without a guest version. | No verified macOS 14 L3 environment. Confirming an existing guest or identifying an existing Mac at the floor belongs to Issue #12. |
| Current Mac host | macOS 27.2.1, Safari 27.2. | Can support later-version Safari checks, including the macOS 15+ Add to Dock boundary, after separate authorization. It does not establish macOS 14 behavior. |
| Physical devices | No approved-floor device was identified or used in this assessment. | Issue #12 retains the physical configurations needed for hardware-specific L3 and L4 observations. |

## Task worktree MCP enrollment disposition

The exact task root is `/Users/daniel/.codex/worktrees/issue-9-minimum-os-support/safari-dark-mode-extension`. The owner reports that ChatGPT independently checked the GPT Repo MCP inventory on 2026-12-08 and confirmed this root is currently absent. Available session evidence does not establish whether the root was enrolled during bootstrap. Current absence does not establish historical non-enrollment.

Use the conservative **`registered-or-potentially-outstanding`** disposition while historical provenance remains unresolved. This label does not assert that registration is currently present. The distinction follows the [existing bootstrap evidence record](../rendering-feasibility/worktree-bootstrap.md#evidence-only-integration-bootstrap). No enrollment, configuration, or root-registry change was made in this follow-up.

## L2 checks

### Safari capabilities probe

The Issue #3 probe was archived from commit `e827c4b04204e31bff3e9e2a2481f526f8c1a786` into a disposable copy. These commands passed: `npm ci --ignore-scripts --no-audit`, lint, typecheck, tests (209 passed, 0 failed), coverage, build, and package.

| Artifact or check | Observed result |
|---|---|
| MV2 packaged-resource inventory | `0b0a4de961fe95501602690836d5bc9c053ed1cbd3163d3abddd3e0dca92ed9c` |
| MV3 packaged-resource inventory | `c36e6ace1a763115ff77617377f34c5f34c3ca9e8b67deb1d10c6352b2be2af2` |
| Explicit MV3 iOS Simulator wrapper build | Passed with app and extension deployment targets set to iOS 16.0, unsigned. App ID `org.example.SafariCapabilities.mv3`; extension ID `org.example.SafariCapabilities.mv3.Extension`. |
| Explicit MV3 macOS wrapper build | Passed with app and extension deployment targets set to macOS 13.0, unsigned. Same app and extension IDs. |

The generated projects’ defaults were not candidate evidence: the default iOS app target was 17.0, its extension was 15.0, and both macOS targets were 12.0. Only the explicit unsigned overrides above establish package build feasibility at 16/13. No wrapper was installed.

### Corrected renderer probe

The Issue #4 renderer was archived from commit `d009dae53628ba4ac9f013f9f1d56177e0d49929`. In the disposable copy, dependency installation, lint, typecheck, corrected localhost and public comparison builds, and tests passed (84 passed, 0 failed). The default renderer output was not used.

| Corrected artifact | SHA-256 |
|---|---|
| UMD bundle in both packages | `837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13` |
| Localhost package | `9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58` |
| Localhost manifest | `d8f7224faec97525756123a1f815cc0c0e57e89aabe3de80efe33d39ba865a63` |
| Public comparison package | `a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282` |
| Public comparison manifest | `50bdb5aa5664a160ee1a6863c8e2e54d0d5c8037b66fbbe86f1f5b81f3122f6e` |

The package inventory was recomputed as the SHA-256 of sorted lines in the form `<file SHA-256><two spaces><relative path><newline>`, with paths relative to the package root and no `./` prefix. Both package hashes matched the Issue #4 record. Each package was passed through Xcode 27.2’s `safari-web-extension-packager` and built unsigned for iOS Simulator 16.0 and macOS 13.0. The packager warned that the comparison manifests do not declare icons; the generated projects still compiled successfully.

| Package / platform | App ID, minimum, and tree SHA-256 | Extension ID, minimum, and tree SHA-256 |
|---|---|---|
| Localhost / iOS Simulator | `org.example.issue9renderer.localhost`, 16.0, `e4d3be54a119349f4d77e645a67a15c36d6047993bac65deca4bbf6af83d6060` | `org.example.issue9renderer.localhost.Extension`, 16.0, `51917abe455bcf7402358d43586e9d1ba5bc7a5abd2e3943f09439a75eb2586b` |
| Localhost / macOS | `org.example.issue9renderer.localhost`, 13.0, `65736571c4f20c28755a6e55bd966f9bf8ec2e464ba5c682f9941b659387a0c1` | `org.example.issue9renderer.localhost.Extension`, 13.0, `a0057528c485fdbac44fd2eb872fbf951ba9df39e3eb1748367ac24433239b13` |
| Public / iOS Simulator | `org.example.issue9renderer.public`, 16.0, `b8b0a4f187ec76dd6436f7f765a8010e8be617b8316195343167249693f6d236` | `org.example.issue9renderer.public.Extension`, 16.0, `c55a233ab97417483b34dd7680f5a0c563e7155af8cd03cfd8ce9df4689e73c0` |
| Public / macOS | `org.example.issue9renderer.public`, 13.0, `9feab2fbeded6e351b9f45fe1fecf7b04f520b83a94a5a48bdd946ca8681daab` | `org.example.issue9renderer.public.Extension`, 13.0, `4fe5344c36b749f6fb3cc8a2b4e0c307d77ea6b964cfb71b34adff22f29aaa74` |

The bundle-tree hashes use the same sorted relative inventory format described above. These are unsigned test wrappers only. The public comparison manifest requests only its recorded Wikipedia, MDN, and OpenStreetMap hosts; the localhost package requests only localhost. Neither package contains the repository’s native-message handler, so these wrapper builds do not test app groups or native messaging.

Host-local logs were left in `/tmp/issue9-capability-l2.8xQgvP`, `/tmp/issue9-renderer-l2.Ce9hyT`, `/tmp/issue9-swift-l2.24626`, and `/tmp/issue9-renderer-wrappers.42132`. These paths are temporary and are not part of the repository record.

### Swift native targets

Using Xcode 27.2’s iPhoneOS 27.2 and macOS 27.2 SDKs, SwiftPM built the `NativePreferences` target from `PreferenceContracts` and the `StoreKitAccess` target for both `arm64-apple-ios16.0` and `arm64-apple-macosx13.0`. All four builds completed successfully in separate scratch paths. The Swift targets’ tests were not run in this cross-compile step.

The approved L2 contract also requires the first-party deterministic suites `NativePreferencesTests` and `StoreKitAccessTests`. `StoreKitAccessTests` passed with exit code 0 using `swift test --package-path Experiments/StoreKitAccess --scratch-path /tmp/issue9-storekit-access-tests --filter StoreKitAccessTests`. The first `NativePreferencesTests` run failed because the generated `Web/dist/resolver.js` fixture was absent; eight tests depended on that file. From `Experiments/PreferenceContracts/Web`, `npm ci --ignore-scripts --no-audit --no-fund` and `npm run build` completed successfully. The suite then passed 17/17 with zero failures using `swift test --package-path Experiments/PreferenceContracts --scratch-path /tmp/issue9-native-preferences-tests --filter NativePreferencesTests`. No source or dependency-version changes were made. These results complete the outstanding deterministic L2 test obligations while preserving the earlier JavaScript checks, unsigned wrapper builds, and Swift cross-compiles. [Approved Issue #9 assurance contract](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7499733748)

## L3 and performance evidence

Safari behavior at the approved iOS 17.0, iPadOS 17.0, and macOS 14.0 floors is **NOT_RUN**. The Xcode 27.2 and 27.3 Beta 2 catalogs offer iOS 17.0, but that runtime is not installed. The host's macOS 27.2.1/Safari 27.2 environment cannot establish the macOS 14 Safari floor. The only saved UTM macOS guest has no version recorded. No physical approved-floor device was identified or used. The owner transferred all remaining L3 and L4 obligations to Issue #12; the transfer preserves their **NOT_RUN** status.

| Approved obligation | Available environment | What remains |
|---|---|---|
| iOS/iPadOS 17 Safari: renderer fallback, schedule behavior, native messaging, and lifecycle | iOS 17.0 is offered by both installed Xcode catalogs but is not installed. | After separate authorization to install the catalog runtime, an iPhone and iPad simulator can support functional L3 checks at the approved OS floor. It cannot establish physical-device claims or L4 observations. L3 is **NOT_RUN** and assigned to Issue #12. |
| macOS 14 Safari: schedule, keyboard shortcuts, native messaging, and lifecycle | No macOS Simulator; one UTM macOS guest has unknown OS version. | Issue #12 can confirm the existing guest version or identify an existing Mac running macOS 14. The newer host cannot establish macOS 14 behavior. L3 is **NOT_RUN** and assigned to Issue #12. |
| Optional Add to Dock boundary on macOS 15+ | The existing host is macOS 27.2.1/Safari 27.2. | The host can test this optional context after separate authorization to sign/install the packaged extension, enable it in Safari, and grant required permissions. The check is **NOT_RUN**, assigned to Issue #12, and does not raise the macOS 14 ordinary-browsing floor. |
| L4 physical/empirical observations | No selected or qualified physical approved-floor/current configurations. | Issue #12's equivalent integrated controls satisfy the transferred T7 obligations. The historical 48.5-minute estimate is not a separate required qualification run. L4 remains **NOT_RUN** until Issue #12 records its applicable physical observations and limitations. |

The frozen T7 subset estimated 48.5 minutes per configuration: F03–F06 combined, 10 minutes; F01, 6 minutes; F02, 5 minutes; S01 active CPU, 2.5 minutes; and S01 idle CPU/memory, 25 minutes. The estimate is preserved as historical planning evidence and was not run. Issue #12's equivalent integrated controls satisfy the transferred T7 obligations; no additional standalone 48.5-minute run is required.

## Owner amendment and specification reconciliation

The Issue #9 body predates the [owner-approved transfer amendment](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505329473), which supersedes its earlier statement that Issue #12 does not remove T7's responsibility to validate candidate minimums. The remaining L3/L4 obligations are assigned to Issue #12, where equivalent integrated controls satisfy T7. The transferred runtime and empirical results remain **NOT_RUN** until recorded there; the transfer does not mark Issue #9 complete.

Issue #3’s observation manifest and Issue #5’s native-bridge records are historical evidence only. T3-C/T3-D remain **UNVERIFIED**; private browsing and natural suspension remain **NOT_RUN**. Add to Dock remains a separate optional L3 check as described in the capability matrix. See the [Issue #3 manifest](../safari-capabilities/issue-3-closeout/observations.manifest.json), [Issue #5](https://github.com/danielbyon/safari-dark-mode-extension/issues/5), and [Issue #8 decision log](../rendering-qualification/decision-log.md).

## Preserved Issue #8 discrepancy

The Issue #8 decision-log header still says draft PR #22 is open for owner readiness review. GitHub records PR #22 as merged on 2026-12-06 in commit `418519ad993dfd0f523f3fe0088cd5c033c90d6c`. This assessment records the discrepancy and leaves the Issue #8 document, issue, and PR state untouched. The protocol remains v1.0; this record does not revise its gates or resolve unrelated historical wording. [Merged protocol commit](https://github.com/danielbyon/safari-dark-mode-extension/commit/418519ad993dfd0f523f3fe0088cd5c033c90d6c) · [PR #22](https://github.com/danielbyon/safari-dark-mode-extension/pull/22)
