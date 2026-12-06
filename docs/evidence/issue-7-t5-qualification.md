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
| Purchase admission and asynchronous races | PASS | Tests reject purchases when current evidence is unknown, when an entitlement arrives during product lookup, when account context changes during preflight, and when a verified result returns after context retirement. Independent service instances also recheck the shared context generation before exposing offers or admitting purchase. The retired result is finished and cannot publish access. |
| Expiration, grace, revocation, and overlap | PASS WITH LIMITATION | Ledger tests cover expiry, grace, overlapping routes, delayed updates, and authoritative revocation. A shared intent blocks peer-ledger restoration after publication failure at the snapshot layer. The service retains the affected finish action and completes it only after a later refresh confirms the durable tombstone. If publishing the intent itself fails, the observing ledger stays fail-closed and retains the invalidation for retry, but peers cannot observe an invalidation that shared storage did not accept. |
| Omission versus explicit revocation | PASS | A complete read omission records `completeReadOmission` and blocks a delayed verified transaction update from restoring access. A later complete authoritative current-entitlements read can confirm and restore the transaction. An explicit verified revocation remains authoritative against delayed positive evidence. |
| Account-context retirement | PASS | Deterministic tests retire an account context while a read or purchase is pending and verify that older work cannot grant access. Cross-process context changes are observed through the shared ledger generation. |
| Restart recovery and unavailable reads | PASS | Restart tests quarantine deserialized positive rows and require a complete current read. Unverified or unsupported transaction updates clear the current confirmation and trigger a fresh read. Incomplete, cancelled, or unavailable reads cannot confirm persisted access. In an already confirmed context, prior verified rows remain bounded by their original expiry. Legacy v1 tombstones migrate as ambiguous retirements, and process-local read counters normalize to the persisted revision. |
| Persistence and authoritative ordering | PASS WITH LIMITATION | File-backed tests launch a bounded child XCTest process, reconcile a shared revocation intent, and verify a delayed update cannot restore access. Existing tests also cover newer-read ordering, cross-process lost-update prevention, and context propagation. The finish action remains pending until a later atomic update confirms the tombstone. If shared storage rejects journal publication, only the observing ledger can fail closed; peer observation depends on successful shared publication. |
| Native/browser wire compatibility | PASS | `AccessResultWireTests.swift`, `Web/tests/authority.test.mjs`, and `Web/tests/browser.test.mjs` cover correlated v1/v2/v3 results, finite and non-expiring evidence, malformed or unmatched replies, stale ordering, and fail-closed bridge behavior. |
| Rendering authorization and cleanup | PASS | Browser tests cover access denial, release and restoration of owned effects, permission withdrawal, expiry, navigation, and cancellation of pending work. `Integration/permanent-access.test.mjs` covers permanent evidence and finite subscription expiry. |

The full package suite passes 60 deterministic Swift tests. The package manifest excludes `StoreKitSessionTests.swift` and its StoreKitTest resource. The suite covers the shared revocation journal with injected publication failures, peer ledgers, and bounded child-process reconciliation. CI also compiles the app-hosted target.

The latest coverage report includes the existing three gated files plus `StoreKitAccessService.swift` and the `NativeAccessResult.swift` wire encoder. Line coverage is 95.15% for `PurchaseRoute.swift`, 93.15% for `EntitlementLedger.swift`, 89.09% for `LedgerSnapshotStore.swift`, 85.60% for `StoreKitAccessService.swift`, and 90.57% for `NativeAccessResult.swift` (90.35% across all five). The existing 90% threshold remains limited to the original three files: 762/837 executable lines (91.04%). The service and wire encoder are reported without new thresholds; Apple's implementation is outside the coverage scope.

## PAC and TAC disposition

| Criterion | Disposition | Candidate evidence and remaining boundary |
| --- | --- | --- |
| PAC-1 storage, messaging, ordering, and lifecycle | PARTIAL | The file ledger uses a cross-process lock and atomic replacement. Current-process tests cover ordering, retirement, recovery, and shared-context generation. No production App Group store, native message handler, or Safari lifecycle hook exists. |
| PAC-2 app and popup mutations | UNCHANGED | Issue #7 changes no settings write path. Settings retention remains an integrated-app obligation. |
| PAC-3 URL identity | UNCHANGED | Issue #7 changes no URL or site identity rules. |
| PAC-4 preview and save | PARTIAL | Deterministic browser tests qualify rendering access and cleanup. Settings and sample-preview flows are outside this package. |
| PAC-5 recovery and sample | NOT_RUN | There is no containing-app sample, support, or recovery UI in this repository slice. |
| PAC-6 native access boundary | PARTIAL | The native value model and correlated wire contract are tested; no production handler publishes those values to Safari. |
| TAC-1 component authority | DOCUMENTED | StoreKit is the trusted entitlement source. The browser remains the final rendering authority and fails closed on missing or malformed evidence. |
| TAC-2 native messages | NOT_RUN | A production handler and message transport are absent. |
| TAC-3 activation and resolution | OBSERVED | Correlated finite and non-expiring evidence passes deterministic parser and receiver tests. |
| TAC-4 URL matrix | UNCHANGED | Issue #7 changes no URL matching behavior. |
| TAC-5 lifecycle and stale work | PARTIAL | First-party refresh, purchase, shared account-context generation, expiry, grace, revocation, browser effect restoration, and pending-work cancellation checks pass. Offline StoreKit evidence after native process recreation and actual Safari handler recreation remain integrated obligations assigned to #12 by the owner-approved transfer. |
| TAC-6 native access | PARTIAL | The adapter and wire producer are tested; a production app and handler are not present. |
| TAC-7 technologies | DOCUMENTED | StoreKit 2, a file-backed experimental ledger, and the existing browser receiver are identified. App Group integration remains open. |
| TAC-8 tests and platform controls | PASS for mandatory deterministic checks; PARTIAL overall | The first-party Swift and browser checks are required CI gates. App-hosted StoreKit tests are separate manual probes. Prior failures are preserved and are not reported as passing. |
| TAC-9 downstream qualification | NOT_RUN | Receiving issue: #12 for integrated app, native handler, Safari lifecycle, device, and full-system qualification. The transfer is owner-approved; no integrated result is claimed. |

## CI and StoreKit observations

Mandatory deterministic CI runs the StoreKit package build and tests, compiles the app-hosted target, runs the permanent-access browser integration test, reports coverage, and runs Swift lint. It installs the Web package's locked dependencies before the Node integration test. The Preference Contracts workflow also runs web lint, type checking, build, coverage, native Swift tests, and popup integration. These engineering checks remain failure-enforcing; no `continue-on-error` is used. The coverage gate remains limited to the original three Swift files. The environment-dependent app-hosted StoreKit runtime probe is a separate manual workflow and does not replace or waive any first-party check.

The StoreKit job for candidate `6cb1db25ac9a5ba7363df13d53ba4f08a99f6ee0` failed at the permanent-access integration step because Node could not resolve `tldts-previous`. The workflow had not installed the Web package's dependencies. Its Swift package tests and host compile had passed. The successor candidate adds the missing `npm ci` step. A clean local install followed by the integration test passes all 3 tests. The hosted failure remains recorded as a failure.

Historical hosted StoreKit runs `47632403768` and `47636588671` also failed. Their result bundles remain available as [artifact 15980780075](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/47632403768/artifacts/15980780075) and [artifact 15981729892](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/47636588671/artifacts/15981729892). Direct `SKTestSession` transaction creation and `Product.purchase()` are recorded as distinct observations. Neither run is treated as passing, and no current-candidate host runtime test is claimed.

The app-hosted suite is compile-checked on the candidate. The historical runtime failures remain failures, not passes or proof of a StoreKit limitation. No StoreKitTest runtime investigation is part of this candidate. Actual Apple-service execution is supplemental feasibility evidence and does not establish deterministic first-party state-machine correctness.

## Effective-revision collision correction

The correction started from PR #23 candidate `cd2db989dcebcdb3778ae1a7ad879e135ed044fb`. When two distinct intents were overlaid on the same unchanged snapshot, the old code advanced the effective revision only once. A preflight captured after the first intent could therefore pass validation after the second. The fix advances the revision for each newly materialized revocation tombstone. Duplicate intents and repeated reads retain the same effective revision, and unrelated active routes remain available.

Three deterministic regressions cover stable, idempotent revision identity; stale preflight returning `alreadyEntitled`; and stale preflight reaching product lookup and purchase admission. Both purchase races keep a separate valid route active. The pre-fix regressions reproduced the collision: revision `3` remained `3` instead of becoming `4`, one result was stale `alreadyEntitled`, and the other reached the purchase action. After the fix, the StoreKit package suite passes 63 tests. The unchanged three-file coverage gate is 759/830 executable lines (91.45%) against 90%; total coverage across the five reported files is 90.58%. Swift lint reports zero violations in 47 files, and the app-hosted target compiles. Exact final candidate identity and hosted mandatory-check links are recorded in the owner-approved [Issue #12 transfer note](https://github.com/danielbyon/safari-dark-mode-extension/issues/12) and [PR #23](https://github.com/danielbyon/safari-dark-mode-extension/pull/23). No StoreKitTest runtime result is claimed.

## Approved T5 transfer to Issue #12

The owner approved this transfer on 2026-12-06 under §9 of the pinned policy. The approved baseline is [Issue #7 T5](https://github.com/danielbyon/safari-dark-mode-extension/issues/7), plan revision `278158ff451193486e2a11925083d65952ab0478`. The receiving obligation is [Issue #12](https://github.com/danielbyon/safari-dark-mode-extension/issues/12). This moves integrated qualification work; it does not pass or waive a criterion, close either issue, or qualify a release.

### Original acceptance criteria carried forward

T5 requires the native access state to represent the supported purchase routes and their lifecycle, including permanent and subscription access, overlapping routes, expiration, grace, observed revocation, and account-context changes. It also requires access decisions to gate website rendering while settings and sample preview, support, and restore remain available. Refresh and invalidation must reach already-open pages at the earliest supported opportunity, including when the containing app is absent or suspended. Option C remains the rule after process recreation: use StoreKit's verified current-entitlements evidence, including locally cached evidence, without requiring network connectivity or routine `AppStore.sync()`. If that offline contract cannot be met, return the observed limitation for owner adjudication before considering option B.

The receiving qualification will use deterministic controls for first-party behavior and actual integrated app, native Safari handler, App Group, wire, and Safari execution for the integration boundary. It will not qualify Apple's verification implementation, purchase presentation, billing, Family Sharing internals, account infrastructure, entitlement cache internals, or service availability.

### Receiving work and prerequisites

1. Recreate the containing app process and native Safari handler offline for permanent and subscription access. Confirm current-entitlements recovery, expiration, grace, observed revocation, overlapping valid routes, authoritative ordering, account-context retirement, and purchase admission.
2. Exercise the production App Group ledger and native/browser wire contract through process recreation (PAC-1, PAC-6, TAC-2, TAC-6, TAC-7).
3. Verify rendering authorization, restoration of extension-owned effects, and cancellation of pending work after access or account-context changes on the supported platform floor (PAC-4, TAC-5, TAC-9).
4. Confirm settings retention and access-independent sample preview, support, restore, and recovery when access expires or becomes unavailable (PAC-2, PAC-4, PAC-5).
5. Confirm refresh while the app is absent or suspended without routine app launches, and invalidate already-open pages at the earliest supported opportunity (TAC-5).

Issue #12 retains its existing prerequisites: the applicable #4 renderer decision, #5 native/extension contract, #6 persistence decisions, this #7 entitlement contract, #8 qualification protocol, #9 platform-floor decision, and the integrated implementation slices needed by each control. Qualification records must bind expected and actual results, exact candidate, OS and Safari builds, controls, artifacts, severity, and remaining limits. Use `SUPPORTED`, `LIMITED`, `UNAVAILABLE`, `NOT_RUN`, and `INCONCLUSIVE` where applicable. Candidate identity and engineering evidence are linked from the [Issue #12 transfer record](https://github.com/danielbyon/safari-dark-mode-extension/issues/12) and [PR #23](https://github.com/danielbyon/safari-dark-mode-extension/pull/23).

### Dispositions, rationale, and residual risk

The table above retains the existing dispositions: PAC-5, TAC-2, and TAC-9 remain `NOT_RUN`; PAC-1, PAC-4, PAC-6, TAC-5, and TAC-6 remain `PARTIAL`; TAC-8 passes mandatory deterministic checks but remains `PARTIAL` overall. No integrated check becomes a pass through this transfer.

Deterministic adapter inputs qualify our route handling, ordering, persistence, purchase races, and browser authorization. Documented StoreKit contracts and verified results are trusted platform inputs. The integrated checks belong in #12 because this candidate does not connect the production App Group store or native Safari handler. Residual risks include offline recovery after real process and handler recreation, app-absent refresh, production message delivery, and Safari rendering cleanup across supported builds. Historical StoreKit host failures remain failures and supplemental feasibility evidence. StoreKitTest runtime investigation is not part of this transfer.

The transfer preserves every acceptance criterion and the offline-access contract. It adds no option B path, no Apple-internal qualification, and no release qualification result. If the accepted offline contract cannot be demonstrated, return the observed limitation for owner adjudication before any access-policy change.

## Independent review

Squirtle's earlier independent review covered the candidate delta from base `f0482b1963d99949df025fc8b676e6605429873d` through `4ab323e7607879eb4df33ba0b2cbd64f6d0c5702`, including a follow-up. It reported no remaining findings at that candidate.

Bulbasaur's independent correction-delta review compared this work with `4ab323e7607879eb4df33ba0b2cbd64f6d0c5702`. It found three gaps: an incomplete read could clear an omission retirement; a failed revocation after a prior omission could lose its verified reason; and the proposed Issue #12 transfer omitted recovery, app-absent refresh, and open-page invalidation obligations. The source and transfer proposal were corrected. Deterministic regressions cover incomplete-read recovery, failed revocation publication and reload, prior omission, and later positive evidence. The 49-test package suite passes.

Pikachu's standards review found that `reconcilePendingRevocations` needed a human-readable code comment; one now describes when it clears uncertainty. The review also raised possible data clumping in the local token and shared generation, and repeated setup in two revocation tests. These were judgment calls. The two values represent separate context scopes, and the tests exercise different failure paths, so they remain separate without a new wrapper type or shared test helper.

Local Cubic review found that `updateSnapshot` captured the prior snapshot separately from the atomic store result. The store now returns both snapshots, and the ledger reconciles them through one helper. Unchanged snapshots skip file replacement. The mutation closure stays under the cross-process lock so each update uses the latest shared state.

Cubic also flagged the transaction-update stream for dropping unverified and unsupported events. The adapter now surfaces those events, and the service invalidates its current confirmation and refreshes. Verified unsupported updates finish after that refresh. Deterministic regressions check that an unavailable refresh leaves access unknown and that an unsupported verified update finishes once.

A separate Cubic report said uninterpretable verified entitlements did not mark a current read incomplete. Source inspection confirmed `currentEntitlements(at:)` sets `isComplete` to false when `baseEntitlement` cannot interpret a row, so no code change was needed for that report.

Kuhn's independent review of the journal correction delta first found that a revocation write failure was visible only to the observing ledger. `testFailedRevocationIsVisibleToIndependentLedgers` reproduced a peer accepting delayed positive evidence from the unchanged snapshot. The owner approved the minimal shared journal recorded in ADR 0005.

The follow-up review then found that a failed store reload after purchase preflight could still pass the cached context/revision match, and that the service dropped a revocation's finish action after publication failure. The ledger now fails the match closed on storage uncertainty or unresolved active-context revocation, accepts and retains older-generation intents until their tombstones are durable, and the service retains the finish action until a later refresh confirms the tombstone through an atomic update. This paragraph's prior claim that the journal was absent and implementation paused was stale and has been removed. The independent follow-up review confirmed the code findings are fixed and retired-generation intents remain reconcilable; its only remaining finding was this stale pending-status statement. The reviewer then read-checked the correction and returned CLEAR. Review coverage includes entitlement ordering, recovery, refresh and cancellation, service context and purchase checks, file and cross-process ordering, wire encoding, browser authorization, coverage reporting, ADR rationale, and T5 dispositions. Reviews were read-only against base `4ab323e7607879eb4df33ba0b2cbd64f6d0c5702` plus the correction delta.

Local Cubic review raised one P1, claiming a revocation from a retired generation could remain pending because the store rejects it. We disputed that finding for the current implementation: the store accepts intents at or below the shared generation and commits their tombstones before an older-context update returns `.ignoredRetiredContext`. The reviewed case that remains rejected is a generation newer than the shared snapshot, which is not a retired context; failing closed and retaining that unconfirmed intent avoids discarding it or finishing its transaction. This liveness concern remains disputed; the deterministic tests do not claim behavior for an ahead-of-store generation.

A later local review flagged the paired current-entitlement confirmation optionals; the service now stores them in one `CurrentEntitlementConfirmation`. Another pass found that the `Product.purchase()` result path could drop a revocation's finish action when journal publication failed. The service now keeps that action until a later refresh confirms the durable tombstone. `testPurchaseResultRevocationFinishesAfterDurableRefreshRetry` covers the path, and a separate regression checks an interrupted refresh after the tombstone commit.

A later Cubic pass found that cancellation after the adapter returned but before the ledger mutation could still mark the read complete. `testCancellationBeforeLedgerCommitCannotAuthorizeCompleteRead` reproduced the failure. The ledger now checks cancellation inside the mutation, and the service checks again before storing current-process confirmation. The regression passes.

An intermediate local Cubic pass found one P2 about the journal reconciliation sequence. It combines intent overlay, tombstone persistence and read-back, intent clearing, and the requested mutation under the existing lock. This order matches the approved contract and makes the tombstone durable before the requested mutation proceeds, so the implementation was retained. The finding remains a disputed maintainability judgment. The final local Cubic pass after the evidence update found no issues. Cubic reviewed the local diff without repository-specific context.

The independent Spec review returned CLEAR. It found no missing approved requirement, unrequested scope, or first-party defect. The independent Standards review found no hard violation of `AGENTS.md`. It reported possible duplicated ordering comparisons and a possible data clump between `RevocationIntent` and `TransactionKey`. The two types represent persisted and in-memory keys, so they remain separate. The duplicated comparison is short and follows the same ordering rule in both locations. Both reviews examined the working-tree correction delta from `4ab323e7607879eb4df33ba0b2cbd64f6d0c5702` and were read-only.

Bulbasaur's independent read-only review of the correction delta from `cd2db989dcebcdb3778ae1a7ad879e135ed044fb` returned CLEAR. It covered per-intent revision advancement and overflow, duplicate and replay stability, both purchase-preflight interleavings, independent routes, and the approved T5 transfer matrix.

## Deferred integrated qualification

The integrated checks above remain `NOT_RUN`; their transfer to Issue #12 is approved, not their completion. If the accepted offline-access contract cannot be demonstrated in the receiving qualification, return the observed limitation for owner adjudication before considering option B. Option B and production licensing infrastructure are not implemented.
