# Issue #7 T5 qualification matrix

Policy pin: release `2026.11.27`, revision `a536fa90a473c346ac5df8b12125a6d2e877ee78`.

Approved baseline: [Issue #7 T5](https://github.com/danielbyon/safari-dark-mode-extension/issues/7), reviewed plan revision `278158ff451193486e2a11925083d65952ab0478`. The current candidate is the draft [PR #23](https://github.com/danielbyon/safari-dark-mode-extension/pull/23); its exact head commit is recorded in the PR and delivery summary.

This matrix separates first-party correctness from documented StoreKit contracts and integrated qualification. StoreKit's documented API behavior and verified transaction results are trusted inputs. Historical host failures remain failures and supplemental feasibility evidence.

## Qualification boundary

The deterministic suite supplies product values, current-entitlement observations, purchase outcomes, transaction updates, and completion callbacks at the StoreKit adapter boundary. It evaluates our route checks, admission rules, ordering, persistence, account-context handling, and browser authorization. It does not qualify Apple's verification, purchase presentation, billing, Family Sharing, account infrastructure, cache internals, or service availability.

Option C remains in force. After a native process starts, persisted positive ledger rows stay quarantined until a complete current-entitlement read confirms them. A verified permanent entitlement carries explicit versioned non-expiring evidence. Refresh does not call `AppStore.sync()`; synchronization remains available through explicit restore.

## Deterministic first-party coverage

| Area | Disposition | Evidence |
| --- | --- | --- |
| Route and product interpretation | PASS | `StoreKitAccessTests/EntitlementLedgerTests`: purchase admission rejects missing products, identifier mismatches, product-type mismatches, and a verified result for a different route. Access-state tests cover overlapping individual, Family Sharing, subscription, and permanent routes. |
| Purchase admission and asynchronous races | PASS | Tests reject purchases when current evidence is unknown, when an entitlement arrives during product lookup, when account context changes during preflight, and when a verified result returns after context retirement. The retired result is finished and cannot publish access. |
| Expiration, grace, revocation, and overlap | PASS | Ledger tests cover original subscription expiry, the verified grace boundary, explicit revocation of one transaction, delayed positive results after revocation, and other active routes that remain valid. |
| Omission versus explicit revocation | PASS | A complete read omission records `completeReadOmission`; a later verified transaction update can restore that transaction. An explicit verified revocation remains authoritative against delayed positive evidence. |
| Account-context retirement | PASS | Deterministic tests retire an account context while a read or purchase is pending and verify that older work cannot grant access. Cross-process context changes are observed through the shared ledger generation. |
| Restart recovery and unavailable reads | PASS | Restart tests quarantine deserialized positive rows and require a complete current read. Unverified or unsupported transaction updates clear the current confirmation and trigger a fresh read. Incomplete or unavailable reads cannot confirm persisted access. In an already confirmed context, prior verified rows remain bounded by their original expiry. Legacy v1 tombstones migrate as ambiguous retirements, and process-local read counters normalize to the persisted revision. |
| Persistence and authoritative ordering | PASS | File-backed tests launch a child XCTest process, commit a newer read, then apply an older parent read and a parent update. The child result remains persisted and the older read is rejected. Independent ledger tests also cover lost-update prevention and context propagation. |
| Native/browser wire compatibility | PASS | `AccessResultWireTests.swift`, `Web/tests/authority.test.mjs`, and `Web/tests/browser.test.mjs` cover correlated v1/v2/v3 results, finite and non-expiring evidence, malformed or unmatched replies, stale ordering, and fail-closed bridge behavior. |
| Rendering authorization and cleanup | PASS | Browser tests cover access denial, release and restoration of owned effects, permission withdrawal, expiry, navigation, and cancellation of pending work. `Integration/permanent-access.test.mjs` covers permanent evidence and finite subscription expiry. |

The required StoreKit package run currently contains 44 deterministic Swift tests. The package manifest excludes `StoreKitSessionTests.swift` and its StoreKitTest resource. CI still compiles the app-hosted target so its first-party test code must build.

## PAC and TAC disposition

| Criterion | Disposition | Candidate evidence and remaining boundary |
| --- | --- | --- |
| PAC-1 storage, messaging, ordering, and lifecycle | PARTIAL | The file ledger uses a cross-process lock and atomic replacement. Current-process tests cover ordering, retirement, and recovery. No production native message handler or Safari lifecycle hook exists. |
| PAC-2 app and popup mutations | UNCHANGED | Issue #7 changes no settings write path. Settings retention remains an integrated-app obligation. |
| PAC-3 URL identity | UNCHANGED | Issue #7 changes no URL or site identity rules. |
| PAC-4 preview and save | PARTIAL | Deterministic browser tests qualify rendering access and cleanup. Settings and sample-preview flows are outside this package. |
| PAC-5 recovery and sample | NOT_RUN | There is no containing-app sample, support, or recovery UI in this repository slice. |
| PAC-6 native access boundary | PARTIAL | The native value model and correlated wire contract are tested; no production handler publishes those values to Safari. |
| TAC-1 component authority | DOCUMENTED | StoreKit is the trusted entitlement source. The browser remains the final rendering authority and fails closed on missing or malformed evidence. |
| TAC-2 native messages | NOT_RUN | A production handler and message transport are absent. |
| TAC-3 activation and resolution | OBSERVED | Correlated finite and non-expiring evidence passes deterministic parser and receiver tests. |
| TAC-4 URL matrix | UNCHANGED | Issue #7 changes no URL matching behavior. |
| TAC-5 lifecycle and stale work | PARTIAL | First-party refresh, purchase, account-context, expiry, revocation, browser effect restoration, and cancellation checks pass. Offline StoreKit-cache behavior after native process recreation and actual Safari handler recreation remain integrated obligations. |
| TAC-6 native access | PARTIAL | The adapter and wire producer are tested; a production app and handler are not present. |
| TAC-7 technologies | DOCUMENTED | StoreKit 2, a file-backed experimental ledger, and the existing browser receiver are identified. App Group integration remains open. |
| TAC-8 tests and platform controls | PASS for mandatory deterministic checks; PARTIAL overall | The first-party Swift and browser checks are required CI gates. App-hosted StoreKit tests are separate manual probes. Prior failures are preserved and are not reported as passing. |
| TAC-9 downstream qualification | NOT_RUN | Issue #12 receives the integrated app, native handler, Safari lifecycle, device, and full-system qualification. |

## CI and StoreKit observations

The required StoreKit workflow runs the Swift package build and deterministic tests, the app-hosted target build, the permanent-access browser integration test, coverage reporting, and Swift lint. It installs the Web package's locked dependencies before the Node integration test. The existing Preference Contracts workflow also runs web lint, type checking, build, coverage, native Swift tests, and popup integration. Its coverage gates the browser wire and rendering checks in this matrix.

The StoreKit job for candidate `6cb1db25ac9a5ba7363df13d53ba4f08a99f6ee0` failed at the permanent-access integration step because Node could not resolve `tldts-previous`. The workflow had not installed the Web package's dependencies. Its Swift package tests and host compile had passed. The successor candidate adds the missing `npm ci` step. A clean local install followed by the integration test passes all 3 tests. The hosted failure remains recorded as a failure.

Historical hosted StoreKit runs `47632403768` and `47636588671` also failed. Their result bundles remain available as [artifact 15980780075](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/47632403768/artifacts/15980780075) and [artifact 15981729892](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/47636588671/artifacts/15981729892). Direct `SKTestSession` transaction creation and `Product.purchase()` are recorded as distinct observations. Neither run is treated as passing, and no current-candidate host runtime test is claimed.

The app-hosted suite is compile-checked on the candidate. Apple service execution is deferred because it does not establish first-party state-machine correctness and has failed inconsistently in the preserved environments. Offline evidence from StoreKit after process recreation and delivery to Safari remain integrated obligations.

## Independent review

Squirtle's independent review covered the correction delta from base `f0482b1963d99949df025fc8b676e6605429873d` through the source and test changes, including a follow-up. It reported no remaining findings.

Local Cubic review found that `updateSnapshot` captured the prior snapshot separately from the atomic store result. The store now returns both snapshots, and the ledger reconciles them through one helper. Unchanged snapshots skip file replacement. The mutation closure stays under the cross-process lock so each update uses the latest shared state.

Cubic also flagged the transaction-update stream for dropping unverified and unsupported events. The adapter now surfaces those events, and the service invalidates its current confirmation and refreshes. Verified unsupported updates finish after that refresh. Deterministic regressions check that an unavailable refresh leaves access unknown and that an unsupported verified update finishes once.

A separate Cubic report said uninterpretable verified entitlements did not mark a current read incomplete. Source inspection confirmed `currentEntitlements(at:)` sets `isComplete` to false when `baseEntitlement` cannot interpret a row, so no code change was needed for that report. The final local Cubic review of the full diff found no issues. Cubic could not access repository-specific context, so its review covered the local diff only.

## Deferred integrated qualification

Issue #12 receives these checks when the containing app and native handler exist:

1. Recreate the app process and native Safari handler offline, then verify option C for permanent and subscription access using StoreKit's own current-entitlement evidence.
2. Exercise real account-context changes, expiration, grace, revocation, and overlapping access through the app-to-handler contract.
3. Verify settings retention, Safari rendering denial, restoration of owned effects, and cancellation of pending work on supported platforms.

The owner-directed boundary in this task approves deterministic first-party checks and leaves these integrated obligations open. If StoreKit cannot satisfy the accepted offline-access contract, record the observed limitation and request owner adjudication before considering option B. No option B implementation or production licensing infrastructure is authorized.
