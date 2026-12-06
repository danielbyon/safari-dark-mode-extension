# Issue #7 T5 StoreKit access findings

## 1. Candidate and scope

**OBSERVED:** This work uses worktree `/Users/daniel/.codex/worktrees/issue-7-storekit-access/safari-dark-mode-extension`, branch `codex/issue-7-storekit-access`, from baseline `4bc338c778220ac56b64b9fe75117d3867e6bf00`. The pinned process policy is release `2026.11.27`, revision `a536fa90a473c346ac5df8b12125a6d2e877ee78`.

**OBSERVED:** The candidate adds a sibling Swift package, an isolated macOS test host, a local `.storekit` catalog, a browser integration test, a coverage script, and a dedicated workflow. It also updates the existing PreferenceContracts browser access consumer and its tests. It does not change the PreferenceContracts Swift package or its workflow, a production app project, native messaging, production signing, App Groups, or App Store Connect.

**INFERRED:** StoreKit 2 can supply verified purchase evidence for a containing app. This repository does not yet have a containing app target or Safari native handler, so the package does not establish that the handler can read or refresh StoreKit state on every supported platform.

**OBSERVED:** Issue #6 confirmed its diff does not touch `Scripts/swift-tools-local.sh` or the StoreKitAccess paths. Issue #7 added the three StoreKit lint roots there. It leaves `Experiments/PreferenceContracts/Package.swift` and `.github/workflows/preference-contracts.yml` unchanged and uses `Experiments/StoreKitAccess/Package.swift` and `.github/workflows/storekit-access.yml` for its package and workflow.

**COORDINATED:** Issue #8's checkpoint F/G handoff owns the T6/T7 dependency, output, qualification-method, and floor-selection text, the integrated qualification row, and directly conflicting threshold-freeze language in `docs/plans/technical-feasibility.md`. Issue #7 limits that file to T5 and the adjacent #7 evidence paragraph and leaves those #8 sections untouched. Issue #7 does not edit `Experiments/PreferenceContracts/Package.swift` or `.github/workflows/preference-contracts.yml` assigned to Issue #6.

## 2. Evidence labels

- **DOCUMENTED:** Supported by current Apple documentation.
- **OBSERVED:** Reproduced in this candidate or its local test output.
- **SIMULATED:** Exercised by a deterministic state-machine test or local catalog metadata.
- **INFERRED:** Follows from documented APIs and the current repository structure, but was not exercised end to end.
- **UNVERIFIED:** Requires a test host, platform, account, or configuration that was not available or authorized.
- **NOT_RUN:** No execution evidence exists for that control.

## 3. Local catalog and purchase routes

**SIMULATED:** The local catalog defines these placeholder products:

| Route | Local price | Type | Family Sharing | Subscription group |
| --- | ---: | --- | --- | --- |
| Individual Annual | $1.99/year | Auto-renewable | Off | Annual Access |
| Family Annual | $3.99/year | Auto-renewable | On | Annual Access |
| Permanent Access | $6.99 once | Non-consumable | On | None |

The two annual products have a one-week free introductory offer. They share one subscription group; Family Annual has the higher local group level. The offer lookup uses StoreKit's localized display price, group identifier, group-level introductory-offer eligibility, and Family Sharing flag. These behaviors are represented in `StoreKitAccessService` and the local catalog file.

**DOCUMENTED:** StoreKit local configuration files can describe products, subscription groups, introductory offers, Family Sharing, and local test prices without creating or changing App Store Connect products. The test environment is global, so tests that mutate it must run serially. See [Setting up StoreKit Testing in Xcode](https://developer.apple.com/documentation/xcode/setting-up-storekit-testing-in-xcode) and [SKTestSession](https://developer.apple.com/documentation/storekittest/sktestsession).

**UNVERIFIED:** The product identifiers in the local catalog are examples. No production product IDs, app record, platform availability, storefront price, Family Sharing account, or subscription group has been created. Apple's app-record platform controls and StoreKit product metadata still need owner review before production identities are established. See [Add platforms to an app record](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-platforms/) and [Product](https://developer.apple.com/documentation/storekit/product).

## 4. Entitlement transition contract

The experiment models these rules:

1. Only a verified StoreKit transaction can add access. Unverified rows make a read incomplete and cannot grant access.
2. A subscription uses its verified transaction expiry. During verified billing grace, the boundary is StoreKit's `gracePeriodExpirationDate`; the client does not calculate a grace duration.
3. A permanent purchase has an explicit `.nonExpiring` boundary. It does not receive a fabricated timestamp or lease.
4. `unknown`, `refreshing`, `inactive`, and `valid` remain distinct. A failed or incomplete read cannot turn unknown into inactive or extend cached evidence.
5. An incomplete or unavailable read retains previously verified evidence in the same account-context generation. Finite evidence remains bounded by its original expiry. Non-expiring evidence remains usable until a complete read, verified revocation, or established context change retires it.
6. Each transaction is keyed by its exact transaction ID. A verified revocation writes a durable tombstone for that ID. Delayed positives cannot restore it, and revoking one ID leaves another active ID alone.
7. A refresh ticket carries attempt generation, account-context generation, and the ledger revision captured before the StoreKit read. A stale complete read cannot remove evidence published after that revision. Attempt ordering does not cancel an independent verified revocation.
8. Evidence, tombstones, read outcome, and revision are encoded in one snapshot and written with an atomic file replacement. A storage write error quarantines the in-memory result as unknown.

**SIMULATED:** Thirty-three deterministic Swift tests cover wire encoding, ordering, expiry and grace boundaries, context retirement, individual and Family-shared permanent access, purchase-offer decisions, both stale-read orderings, purchase preflight races, and deadline cancellation. One test simulates interruption after the snapshot write succeeds but before the actor publishes its new in-memory state.

**DOCUMENTED:** StoreKit exposes `Transaction.currentEntitlements`, signed verification results, subscription status, renewal state, and renewal information. Current entitlements include non-consumables and active or grace-period auto-renewing subscriptions; refunded or revoked purchases are excluded. See [currentEntitlements](https://developer.apple.com/documentation/storekit/transaction/currententitlements), [VerificationResult](https://developer.apple.com/documentation/storekit/verificationresult), [RenewalState](https://developer.apple.com/documentation/storekit/product/subscriptioninfo/renewalstate), and [gracePeriodExpirationDate](https://developer.apple.com/documentation/storekit/product/subscriptioninfo/renewalinfo/graceperiodexpirationdate).

## 5. Permanent access compatibility

**APPROVED:** The owner approved wire version 2 with an explicit validity discriminator. The native result encodes finite evidence as `evidence.validity = { kind: "finite", validUntil: <epoch milliseconds> }` and permanent evidence as `evidence.validity = { kind: "nonExpiring" }`. It omits transaction identifiers, and the encoder rejects non-expiring state without an active permanent route and transaction.

**OBSERVED:** The native encoder and wire tests are in `Experiments/StoreKitAccess/Sources/StoreKitAccess/NativeAccessResult.swift` and `Experiments/StoreKitAccess/Tests/StoreKitAccessTests/AccessResultWireTests.swift`. The repository still has no native message handler that publishes this result to Safari.

**OBSERVED:** The compatibility migration touches these producers, consumers, fixtures, documents, and tests:

| Role | Files or tests | Migration record |
| --- | --- | --- |
| Native producer | `NativeAccessResult.swift`; `AccessResultWireTests.swift` | The producer now emits wire version 2 and represents validity as either finite or non-expiring. Its tests construct and inspect the encoded payload. |
| Browser consumers | `Web/src/activation.ts`; `Web/src/receiver.ts` | The parser keeps version 1 finite evidence working and accepts only the exact version 2 finite or non-expiring shape. Unknown versions and malformed evidence grant no access. |
| Wire test vectors | `Web/tests/authority.test.mjs`; `StoreKitAccess/Integration/permanent-access.test.mjs` | Tests build messages inline; the repository has no separate JSON wire fixture. |
| StoreKit catalog fixture | `Tests/StoreKitAccessTests/Resources/StoreKitConfiguration.storekit` | The local catalog covers subscription, Family Sharing, introductory offer, and permanent product metadata. It uses placeholders; production product setup remains open. |
| Documentation | `docs/adr/0005-commercial-feature-access.md`; `docs/plans/native-web-extension-contracts.md`; `docs/plans/technical-feasibility.md`; this report | The approved compatibility change and its rationale are recorded with the native/browser contract and feasibility findings. |
| Regression coverage | `AccessResultWireTests.swift`; `Web/tests/authority.test.mjs`; `Web/tests/browser.test.mjs`; `Integration/permanent-access.test.mjs`; StoreKit ledger, service, deadline, and host tests | Coverage includes version 1 finite compatibility, version 2 finite and non-expiring data, malformed and unsupported evidence, ordering, rendering release, local purchases, plan changes, and restore. The app-hosted purchase scenario remains unqualified because its StoreKit session cannot supply transactions in this environment. |

**OBSERVED:** `Experiments/PreferenceContracts/Web/src/activation.ts` accepts existing version 1 finite evidence and version 2 finite or non-expiring evidence. The v2 parser rejects missing, malformed, extra, or unsupported validity shapes. It reads a safe revision before inspecting the version or payload, ignores older replies, and poisons an unusable revision. A conflicting same-revision reply fails closed; authority returns only after a newer recognized result.

**OBSERVED:** `Experiments/PreferenceContracts/Web/src/receiver.ts` schedules deadlines only for finite evidence. Non-expiring evidence has no browser timer. A bridge failure can retain evidence from a recognized native result; a malformed or unsupported reply clears it. Permission, Pause Everywhere, and revocation still gate rendering and pending work.

**OBSERVED:** `Experiments/StoreKitAccess/Integration/permanent-access.test.mjs` covers malformed permanent evidence, a v2 permanent entitlement that remains valid at a very large time without scheduling an expiry timer, and finite subscription expiry. The full web regression suite also covers stale replies, revision conflicts, bridge failure, worker recreation, permission withdrawal, and effect release.

**APPROVED:** Permanent access has no timer boundary. The owner requires revocation timing to be measured and does not promise that Safari will wake immediately to receive a StoreKit update.

## 6. Refresh, restore, and platform lifecycle

**DOCUMENTED:** `Transaction.updates` supplies transaction changes while the process is running; Apple does not promise that it wakes a suspended or terminated Safari extension. `AppStore.sync()` forces synchronization and may prompt, so this package calls it only through the explicit `restorePurchases()` operation. See [Transaction updates](https://developer.apple.com/documentation/storekit/transaction/updates) and [AppStore.sync()](https://developer.apple.com/documentation/storekit/appstore/sync%28%29).

**OBSERVED:** The package exposes transaction-listener start and stop methods, refresh, restore, and account-context-change operations. No Safari lifecycle hook calls them in this repository.

**DOCUMENTED:** Apple says `Transaction.currentEntitlements` includes the latest transaction for subscriptions in the `subscribed` or `inGracePeriod` state. This adapter needs the signed grace-period end, so after seeing an expired subscription transaction it calls `Product.products(for:)` and then reads `subscription.status`. Apple describes product lookup as a request for data from the App Store and documents that it can throw. If product or status lookup fails, this implementation marks the entitlement read incomplete and fails closed. Whether StoreKit's local cache can satisfy both lookups offline has not been qualified ([current entitlements](https://developer.apple.com/documentation/storekit/transaction/currententitlements), [product lookup](https://developer.apple.com/documentation/storekit/product/products%28for%3A%29), [grace-period end](https://developer.apple.com/documentation/storekit/product/subscriptioninfo/renewalinfo/graceperiodexpirationdate)).

**OBSERVED:** `testCurrentEntitlementsRestoreAccessAfterServiceRecreation` creates a second `StoreKitAccessService` over the same ledger inside one app-hosted XCTest process. It is an object-recreation test, not process termination/restart or native Safari extension-handler recreation. The test verifies that persisted positive evidence starts as unknown with no active routes, then asks StoreKit for current entitlements. The host run failed during the purchase setup before reaching those assertions.

**OBSERVED:** The repository has no tracked production containing-app project, product bundle identifiers, entitlements, App Group configuration, or native Safari message handler. No production process-lifecycle or browser-to-native access path could be exercised.

**OBSERVED:** The package builds on the local Xcode 27.2 toolchain and cross-builds its library target for `arm64-apple-ios16.0`. Its manifest declares macOS 13 and iOS 16 as platform minimums.

**UNVERIFIED:** Runtime reads from a Safari native handler on macOS, iPhone, and iPad have not been demonstrated. Refresh without routine app launches, account changes, and extension wake behavior also remain unverified.

**INFERRED:** StoreKit does not provide this experiment with a stable Apple Account identity or an explicit freshness watermark for `currentEntitlements`. `accountContextDidChange()` therefore requires a host-observed context change. The package cannot detect an Apple Account transition on its own. Until a host can establish a stable context, cached evidence from an ambiguous context must not be used to grant access.

## 7. Browser access and retained settings

**OBSERVED:** The browser consumer now accepts approved v2 non-expiring evidence while denying malformed or unsupported evidence. Tests exercise the receiver's effect-release callback and pending-read cancellation. They do not run the Safari extension or prove restoration of a real webpage. Settings, samples, support, and restore flows were not changed.

**NOT_RUN:** This package has no product UI or containing app. Preservation of configuration, sample preview, support, and restore availability is a contract boundary only; it has not been demonstrated in an integrated app.

## 8. PAC and TAC evidence

| Contract | Result | Evidence |
| --- | --- | --- |
| PAC-1 storage, messaging, ordering, and lifecycle | PARTIAL | The experimental ledger persists ordering evidence and quarantines deserialized positives until StoreKit confirms them in the current process. No native-message or extension lifecycle integration exists. |
| PAC-2 app and popup mutations | UNCHANGED | The experiment adds no settings write path. |
| PAC-3 URL identity | UNCHANGED | The experiment does not change URL or site identity. |
| PAC-4 preview and save | PARTIAL | Browser tests accept explicit v2 permanent evidence and deny malformed evidence for ordinary rendering and live preview. Settings behavior remains outside this package. |
| PAC-5 recovery and sample | UNVERIFIED | No containing-app sample, support, or recovery UI was changed or exercised. |
| PAC-6 native access boundary | PARTIAL | Verified StoreKit evidence is modeled; no native message handler publishes it to Safari. |
| TAC-1 component authority | DOCUMENTED | StoreKit is the evidence source; the browser still applies its existing native access contract. |
| TAC-2 native messages | NOT_RUN | No handler or message contract is present. |
| TAC-3 activation and resolution | OBSERVED | The browser parser preserves v1 finite evidence and accepts only recognized v2 finite or non-expiring evidence. |
| TAC-4 URL matrix | UNCHANGED | No URL matching changes were made. |
| TAC-5 lifecycle and stale work | PARTIAL | Ledger tests cover refresh ordering, same-context purchase preflight changes, revocation, and context retirement. The host test recreates only a service object within one process; Safari process wake, native handler recreation, offline recovery, and real open-page restoration remain unverified. |
| TAC-6 native access | PARTIAL | The StoreKit adapter compiles; no production app or native handler publishes its result to Safari. |
| TAC-7 technologies | DOCUMENTED | StoreKit 2, an atomic JSON prototype ledger, and the existing browser receiver are identified. Production persistence and App Group integration remain open. |
| TAC-8 tests and platform controls | PARTIAL | The Swift package executes 38 tests: 34 pass and four app-host-only StoreKit cases skip. The Xcode host builds. The local My Mac control returned `StoreKitError.notEntitled`; in hosted PR #23, a direct `SKTestSession.buyProduct` control produced a matching verified current entitlement, but the subsequent `Product.purchase()` timed out. The hosted app-test suite ran six tests: two passed and four StoreKit cases failed. Three browser integration tests and 191 web tests pass. |
| TAC-9 downstream qualification | NOT_RUN | Integrated qualification remains with Issue #12. |

## 9. Validation record

**OBSERVED (2026-12-05):** On Xcode 27.2 and Swift 6.4.2, `swift test --package-path Experiments/StoreKitAccess --disable-automatic-resolution --enable-code-coverage` executes 38 tests: 34 pass and four app-hosted StoreKit cases are skipped. The catalog-shape test passes. Deterministic regressions confirm that persisted positives remain quarantined through transaction updates; a newer empty read rejects an older positive read whether it applies before or during the newer read; same-context entitlement changes invalidate purchase preflight during product lookup; unavailable reads block purchase; and delayed purchase evidence is rejected after an account-context change. The deadline helper cancellation regression also passes.

**OBSERVED (2026-12-05):** The deterministic coverage script reports 437 of 465 executable Swift source lines covered, or 93.98%, for `PurchaseRoute.swift`, `EntitlementLedger.swift`, and `LedgerSnapshotStore.swift`. `StoreKitAccessService.swift` is excluded because the StoreKit runtime scenario cannot run in the SwiftPM test host. That adapter compiles but is not runtime-qualified.

**OBSERVED:** `swift build --disable-automatic-resolution --triple arm64-apple-ios16.0` builds the package library for iOS. The root `Scripts/swift-tools.sh lint` includes the StoreKit source, test, and Xcode host roots. Package-scoped SwiftFormat and SwiftLint checks pass with zero violations across the StoreKit Swift files.

**HOSTED (2026-12-05):** The [PR #23 StoreKit workflow](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/47596153228) passed package build and tests, then failed its app-hosted macOS suite. Six host tests ran: the deadline and catalog tests passed; four StoreKit tests failed. In `testDirectStoreKitTransactionControlAgainstAppPurchase`, `SKTestSession.buyProduct` created a transaction visible in `allTransactions` and as a matching verified `Transaction.currentEntitlements` result. The test cleared that transaction before calling the real `Product.purchase()` route, which timed out. This positive control qualifies direct StoreKitTest transaction creation on that runner, not the purchase API. The suite also timed out while seeding the service-recreation test and while checking local subscription purchase and the account-context purchase race. The run used an app-hosted macOS target, not a Simulator. The runner logged an `.xcresult` at `/Users/runner/Library/Developer/Xcode/DerivedData/StoreKitAccessHost-fpyhkdnufyhovwbrrmsim/Logs/Test/Test-StoreKitAccessHost-2026.12.06_02-03-51-+0000.xcresult`, but uploaded no artifact. The GitHub job log is the preserved hosted record; local `.xcresult` bundles are listed above.

**OBSERVED:** The StoreKit integration suite passes 3/3 tests. The PreferenceContracts web suite passes 191/191 tests; its npm build, strict TypeScript typecheck, and Biome lint also pass.

**OBSERVED (2026-12-05):** The final Xcode 27.2 host run used the arm64 `My Mac` destination with parallel testing disabled. The test bundle built and ran five tests: the catalog and deadline-cancellation tests passed; the offline handler-recreation, purchase-plan-restore-refund, and delayed-purchase tests failed because `Product.purchase()` did not return a transaction within 15 seconds. The handler-recreation test did not reach `Transaction.currentEntitlements`; the delayed-result gate was not reached. The result bundle is `/tmp/issue7-host-review-fixes-verified-20261205.xcresult`.

**OBSERVED (2026-12-05):** After the final code corrections, `xcodebuild ... build-for-testing` succeeds for the arm64 macOS host and test bundle, and the library cross-build succeeds for `arm64-apple-ios16.0`. The scheme destination is `My Mac`; no simulator device was part of this macOS host session.

**OBSERVED (2026-12-05, earlier host attempt):** `SKTestSession` logged `SKServiceErrorDomain Code=2` with underlying `SKInternalErrorDomain Code=4` when saving the configuration, clearing overrides or transactions, and setting locale or subscription time rate. The local `Product.purchase()` operation timed out even after the service started `Transaction.updates`. A separate probe of `SKTestSession.buyProduct(identifier:options:)` returned `StoreKitError.notEntitled`. StoreKitTest could not drive the local transaction flow on this host. The run cannot establish StoreKit behavior on a working test host.

**OBSERVED (2026-12-05, direct-control diagnostic):** The final Xcode 27.2 run used the same `My Mac` host, embedded `StoreKitConfiguration.storekit`, and `com.example.safaridarkmode.individual.annual` product identifier for the direct StoreKitTest control and the actual `Product.purchase()` path. The bundle path in the result attachment confirms the configuration was copied into the test host. `SKTestSession.buyProduct` threw `StoreKitError.notEntitled`; `allTransactions` and verified current entitlements contained no matching product, and setting `disableDialogs` did not take effect (`dialogsDisabled=false`). The test then cleared direct transaction evidence and called the real purchase API. StoreKit logged that it was adding the payment and launched `StoreKitUIServiceMac`, but the purchase did not return within 15 seconds. At that point the host was inactive, had no key window, and StoreKit logged twice that `com.example.storekit-access-test-host` was “not installed for development.” These observations point to the test host's development-install and purchase-presentation context as the blocker; the purchase operation itself reached StoreKit, so this is not only an XCTest deadline-helper timeout. The diagnostic result is `/tmp/issue7-direct-control-final-20261205.xcresult`, exported attachments are in `/tmp/issue7-direct-control-final-attachments-20261205/`, and the filtered system log is `/tmp/issue7-storekit-unified-log-final-20261205.txt`. Since the direct control did not succeed, the three purchase-dependent tests were not rerun. This failure does not determine whether StoreKit can restore locally cached entitlements offline in a valid app context.

**OBSERVED (2026-12-05):** A diagnostic run with Xcode 27.3 Beta 2 on the same macOS 27.2.1 host also ran two tests with one pass and one failing purchase scenario. Its result bundle is `/tmp/issue7-storekitaccess-beta273-host.xcresult`. This separate host attempt also failed; it does not replace the failed direct control above, and hosted CI qualification remains outstanding.

**OBSERVED (2026-12-05):** An earlier local annual transaction appeared in `SKTestSession.allTransactions()` with purchased state and a future expiration, while a direct enumeration of `Transaction.currentEntitlements` returned no rows. The service-recreation test is designed to create annual and permanent purchases through `Product.purchase()`, read current entitlements without `AppStore.sync()`, and reopen the service over the same ledger file. The failed host run did not finish its first purchase, so it did not test StoreKit revalidation. Apple documents `Transaction.currentEntitlements` as the source for current non-consumable and active-subscription access, and Xcode StoreKit Testing as local test data; this candidate has not qualified those behaviors after offline process or native handler recreation ([current entitlements](https://developer.apple.com/documentation/storekit/transaction/currententitlements), [StoreKit Testing in Xcode](https://developer.apple.com/documentation/xcode/setting-up-storekit-testing-in-xcode)).

**NOT_RUN:** Hosted CI, sandbox purchases, Family Sharing accounts, production grace-period settings, physical-device tests, Safari native-handler lifecycle tests, and actual webpage-effect restoration have not run.

## 10. Qualification blockers and next evidence

1. The version 2 non-expiring access contract and its browser parser are approved and locally tested. The containing app still has no native message handler that publishes verified StoreKit state to Safari.
2. The owner selected fail-closed revalidation after process or handler recreation, using StoreKit's verified current entitlements and allowing locally cached StoreKit evidence without network access or routine `AppStore.sync()`. Persisted positive ledger rows cannot establish access alone. Offline recovery for permanent and subscription products, expiration, observed revocation, account-context retirement, and real native Safari handler recreation remain unqualified because the host cannot complete purchase setup. Grace recovery also depends on a product and subscription-status lookup; its offline behavior is unverified. Apple documents that product lookup requests data from the App Store and can throw, but this run does not prove StoreKit lacks usable local cache ([product lookup](https://developer.apple.com/documentation/storekit/product/products%28for%3A%29)). Do not change to option B without owner adjudication.
3. Deterministic tests reject purchase preflight when the account context changes or a same-context entitlement arrives during product lookup. A separate regression rejects purchase evidence returned after account-context retirement. These protect the service state machine, but the host did not return a transaction, so the real purchase flow remains unqualified. The containing app still has no account identity or context detector, so actual account switching and offline continuity across that change remain unqualified.
4. Sandbox and Family Sharing purchases, production grace-period settings, App Store Connect products, production signing, App Group setup, and physical-device qualification remain outside this approval.
5. Safari lifecycle refresh, revocation propagation, and restoration of real open pages remain unverified. Measure propagation when an integrated app and handler exist; do not claim instantaneous invalidation. Issue #12 retains downstream integration qualification.
6. The first independent read-only review (`01a248cb-0ed9-75d0-8fc2-b1d21bec38f8`) found five issues. One fix rejects an older read after a newer read completes. The purchase preflight checks the ledger revision, with a regression for an entitlement that arrives during product lookup. The deadline regression is included. Typed browser evidence now uses direct recognized-union validation. On follow-up, the reviewer found a second ordering case: an older positive read could be applied after a newer empty read began and stay active. `StoredEntitlement.readAttemptGeneration` now marks rows supplied by refresh reads. A later complete read can replace or remove rows from an earlier read while preserving direct verified transaction updates. `testNewerEmptyReadRemovesOlderPositiveReadAppliedWhileInFlight` covers that interleaving. The final independent read-only review confirmed both read orderings, direct-update protection, the purchase revision fence, and typed evidence validation; it found only outdated test counts, which are now updated. The reviewer ran no tests. Local Cubic review found one P2: introductory-offer eligibility checks run serially in `productOffers()`. This is disputed as a performance suggestion because T5 defines no offer-response latency target and no delay was measured; entitlement decisions are unaffected. Revisit parallel lookups when an integrated purchase UI has a latency target. Offline grace recovery remains unverified. Option C stays in place; option B was not implemented. The local and hosted diagnostics leave the real purchase API unqualified; the hosted transaction-injection control succeeded, as recorded above. Hosted CI has now run.
