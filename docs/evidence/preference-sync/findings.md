# Issue #6 preference sync study

## Task identity

- Repository: `danielbyon/safari-dark-mode-extension`
- Issue: #6, Preference Persistence and iCloud Synchronization
- Baseline: `4bc338c778220ac56b64b9fe75117d3867e6bf00`
- Branch: `codex/issue-6-preference-persistence-sync`
- Code validation commit: `087ad77f2e50020dceadf1c96469061152973460`
- Worktree: `/Users/daniel/.codex/worktrees/issue-6-preference-persistence-sync/safari-dark-mode-extension`
- Policy release: `2026.11.27`
- Policy revision: `a536fa90a473c346ac5df8b12125a6d2e877ee78`
- Policy source: [PROCESS.md](https://github.com/danielbyon/development-process/blob/a536fa90a473c346ac5df8b12125a6d2e877ee78/docs/PROCESS.md)

Codex created the branch and worktree from the verified baseline. The primary checkout was clean, and local `main` matched the remote at bootstrap. Issue #6 was open and ready, with no open pull request.

## Execution record

Codex is the sole Issue #6 bootstrap owner. No Issue #6 execution agent was enrolled. Execution continues in this task worktree. The Issue #7 and Issue #8 investigations use separate worktrees. Issue #7 confirmed it is leaving `PreferenceContracts/Package.swift` and `preference-contracts.yml` untouched. Its evidence and T5 plan edits are separate from the Issue #6 evidence path; this task is leaving those shared documents untouched.

No Apple Account, CloudKit container, production capability, signing identity, App Store Connect record, or live iCloud operation was used.

## Baseline validation

The following repository checks passed before source edits:

1. In `Experiments/PreferenceContracts/Web`, `npm run lint`, `npm run typecheck`, `npm run build`, `npm run coverage`, and `node --test tests/resolver.test.mjs` passed. The test run reported 115 passing tests.
2. In `Experiments/PreferenceContracts`, `swift build --disable-automatic-resolution` and `swift test --disable-automatic-resolution --enable-code-coverage` exited successfully.
3. In `Experiments/PreferenceContracts`, `node --test Integration/popup-store.test.mjs` passed. The first invocation used the repository root and could not locate the package-local test; the rerun from the package directory passed.
4. In `Experiments/PreferenceContracts`, `bash report-coverage.sh` exited successfully.
5. From the repository root, `Scripts/swift-tools.sh lint` exited successfully.

The initial `npm ci` reported that npm did not approve the `esbuild` install script. The web lint, typecheck, build, coverage, and resolver tests nevertheless completed successfully.

## Experiment boundary

The candidate adds an internal `PreferenceSyncStudy` target and `PreferenceSyncStudyTests` target to the existing `Experiments/PreferenceContracts` package. The study target depends on the existing `PreferenceStore`; it adds no package dependency, deployment target, production target, CloudKit client, entitlement, or Apple Account interaction.

`SyncFieldPolicy` admits saved global appearance and theme references, theme appearance fields, and persistent site appearance and rule fields. The boundary test exercises global brightness, theme appearance, and site activation, then rejects device scheduling, device pause state, unsaved previews, tab overrides, browsing history, and records without an incarnation. It also rejects deletion of device-only records.

`PreferenceSyncPersistenceAdapter` is the typed boundary between the sync study and the store. Study data is stored in namespaced `study_sync_*` SQLite tables in the experiment database. The adapter does not expose a database handle. It leaves the existing `PRAGMA user_version` at 2; its separate study schema marker is not a production schema commitment.

## Participation and deletion evidence

Deterministic study tests cover initial opt-in where local and cloud copies have independent fields and a conflicting field, ordinary disable while retaining both copies, edits on both sides while disabled, re-enable reconciliation, temporary service unavailability, and account changes while work is in flight. Stale completions are rejected, an old account's outbox is not reassigned to a newly enabled account, and an old acknowledgement cannot clear the new account's queue.

The deletion study covers pending and uncertain outcomes, definitive failures, partial per-zone failures, explicit retries, stale and duplicate acknowledgements, pending and in-flight uploads, and replicas that reconnect after a remote deletion. It retains local preferences, retries only failed zones after a partial result, and requires explicit creation of a new configuration before new uploads can be queued. Stale attempts and same-attempt state regressions cannot replace newer deletion state. An incomplete per-zone result cannot confirm deletion.

The durable adapter rejects enabled or temporarily unavailable participation for any generation of an account/configuration pair with a recorded deletion attempt. Upload acknowledgements are ignored unless their identity remains enabled. A new configuration ID can participate explicitly while old operations remain attached to the deleted configuration.

These are **Simulated** guarantees from deterministic study code and local SQLite tests. They do not prove that CloudKit rejects stale writes or prevents an offline client from recreating a deleted zone. No CloudKit container, Apple Account, or remote deletion was used; those checks are **NOT_RUN**. Apple documents per-zone results for zone modification and a completion result for a zone deletion, but the experiment does not claim server enforcement of its local configuration generation. See [CloudKit zone deletion](https://developer.apple.com/documentation/cloudkit/ckdatabase/delete%28withrecordzoneid%3Acompletionhandler%3A) and [CloudKit zone modification results](https://developer.apple.com/documentation/cloudkit/ckdatabase/modifyrecordzones%28saving%3Adeleting%3Acompletionhandler%3A).

## Durable persistence evidence

The store persists participation, account/configuration identity, engine state and change token, deletion attempts, and outgoing operations. Local preference application and outbox insertion share one SQLite transaction, including edits made while the service is temporarily unavailable. A reopen test verifies that the local value, participation state, and queued operation survive together. A remote batch and its checkpoint share one transaction; rejected batches leave both unchanged and remote changes do not echo into the outbox.

Durability tests reopen the database in a fresh store instance and use separate child processes for existing preference writes and sync-study transactions. Each writer exits from a SQLite trace callback immediately before `COMMIT` or after the commit but before reporting success. The local preference and its outbox entry roll back together before commit and survive together after commit. Remote preference changes and the engine checkpoint show the same all-or-none behavior. These tests establish SQLite and process-boundary behavior for this local experimental store, not CloudKit delivery semantics.

The SQLite namespace is experimental and local to this feasibility package. No production schema, migration, account policy, conflict policy, CloudKit adapter, or supported OS decision is committed by this evidence.

## Participation transition expectations
| Transition | Expected result | Negative control |
| --- | --- | --- |
| Initial opt-in | Reconcile independently populated local and cloud values into the selected configuration. Resolve a conflicting field by the study's stable version ordering and retain unrelated fields from both sides. | No unrelated preference is dropped, no device-only field enters the cloud model, and a local copy is not silently discarded. |
| Ordinary disable | Keep the local and cloud configurations. Local edits continue to work. | No outbox operation is created for edits made while disabled, and disabling does not request cloud deletion. |
| Disabled interval | Local and remote replicas may change independently while no sync is attempted. | Neither side's edits are silently sent during the disabled interval. |
| Re-enable | Reconcile both intervening edit sets and preserve unrelated values; resolve same-field conflicts with the documented comparator. | Do not treat re-enable as a fresh empty configuration or overwrite one replica wholesale. |
| Temporary service or account unavailability | Retain local preferences and account/configuration identity. Queue eligible local changes for the same identity while service is temporarily unavailable. | Do not interpret an unavailable account or service as deletion, clear local data, or redirect old operations to another account. |
| Account change during pending or in-flight work | Move to a consent-required state for the new account. Keep old outbox entries attached to the old identity and reject stale completion callbacks. | Do not upload old-account operations to the new account or let an old acknowledgement clear its queue. |

These outcomes are exercised by deterministic coordinator and persistence tests. The coordinator tests use in-memory replicas; file-backed reopen tests separately verify durable participation identity and account-scoped outbox behavior. No live account transition was exercised.

## Whole-configuration deletion recovery
| Condition | Expected result | Negative control |
| --- | --- | --- |
| Request is interrupted before its local commit | Reopening shows no deletion decision; the prior enabled state remains. | Do not treat an uncommitted request as a remote deletion. |
| Process exits after persisting a pending request but before its acknowledgement | Reopening retains the pending attempt, local preferences, and existing outbox. If the remote result is unknown, record it as uncertain before retrying. | Do not mark deletion confirmed based only on process exit or missing acknowledgement. |
| Some zones fail | Keep the whole configuration unconfirmed and retry only failed zones. | Do not confirm from an incomplete per-zone result or repeat successful zone deletions unnecessarily. |
| Retry follows a later explicit configuration creation | Keep the retry bound to the deleted identity and its original zone set; the new configuration remains active. | Do not retarget an old retry using the current configuration pointer. |
| Deletion arrives for an older generation while a newer generation of the same account/configuration is active | Fence the active participation for that account/configuration pair across generations. Keep its existing outbox entries attached to the old identity and retain local preferences. | Do not leave the newer generation enabled or queue later local edits to it. |
| Delayed or duplicate acknowledgement arrives | Accept only the current attempt and preserve terminal confirmation against older pending or uncertain results. | Do not regress a newer attempt or apply the same completion twice. |
| Deletion races with queued or in-flight upload | Stop starting uploads, reject stale completion, and retain local preferences and existing outbox entries for recovery. | Do not let an upload completion re-enable the deleted identity. |
| Long-offline replica reconnects after deletion | Keep offline edits locally but reject operations for the deleted identity. Join only after an explicit new-configuration action. | Do not allow stale edits to recreate the deleted configuration or enter the new configuration's outbox. |

The local failure, restart, and acknowledgement behavior above is deterministically testable and covered by the study. Whether CloudKit itself rejects a stale write or prevents a client from recreating a deleted zone requires service testing and is not inferred from the simulated generation or tombstone.

## Candidate comparison and T4 recommendation
| Candidate | Fit for this store | Limits to carry into qualification |
| --- | --- | --- |
| [`NSUbiquitousKeyValueStore`](https://developer.apple.com/documentation/foundation/nsubiquitouskeystore) | Small property-list settings can be propagated with little infrastructure. | Apple documents a 1 MB value limit and a 1,024-key limit. Propagation is asynchronous; the API does not provide this study's per-field operation history or whole-configuration deletion protocol. Apple advises against storing sensitive information in it. |
| [`NSPersistentCloudKitContainer`](https://developer.apple.com/documentation/coredata/nspersistentcloudkitcontainer) | A strong option for applications that already store their data in Core Data and can accept managed mirroring. | This repository uses its own SQLite `PreferenceStore`, so adoption requires a storage migration. The API choice alone does not establish the study's field conflict rules, account-consent boundary, or stale-replica deletion fencing. |
| [`CKSyncEngine`](https://developer.apple.com/documentation/cloudkit/cksyncengine-5sie5) with a CloudKit [private database](https://developer.apple.com/documentation/cloudkit/ckcontainer/privateclouddatabase) | Best candidate for a bounded service qualification while keeping the preference record format and merge policy in the app. Apple handles scheduling and retries for transient network, account, and service errors. | The app still supplies records, persists opaque engine state, handles account-change events, and applies app-specific conflict and deletion rules. The API is available from iOS 17 and macOS 14, above this repository's iOS 16 and macOS 13 floors. No floor change or fallback is approved. |
| Direct [CloudKit database operations](https://developer.apple.com/documentation/cloudkit/ckdatabase) | Gives the app the most control over record and zone operations. | The app would own scheduling, change tokens, account changes, retries, and conflict handling. That adds synchronization machinery without resolving the service questions below. |

The study recommends `CKSyncEngine` with the private database for qualification only. Adoption remains undecided until service behavior is measured and the owner resolves how to support the existing deployment floors. ADR 0003 selects last-edit-wins for competing edits but leaves its exact ordering as an implementation decision. This model orders edits by client-supplied timestamp, then replica and operation identifiers. The clock-behind test shows that a later-delivered edit with a lower timestamp loses. The model therefore defines a deterministic candidate rule but does not establish that it meets the accepted last-edit-wins policy under clock skew.

**Owner disposition:** keep production conflict semantics as an open T4 decision. The timestamp model remains an experimentally evaluated candidate, not an approved production policy. This study does not change ADR 0003 and does not claim that strict chronological last-edit-wins is satisfied.

### Conflict-ordering alternatives
| Approach | What it can establish | Limitation for independent offline edits |
| --- | --- | --- |
| Client wall-clock timestamps, as tested here | A deterministic total order using timestamp, replica ID, and operation ID; replicas converge on the same value regardless of delivery order. | Clock skew can make a later edit carry an earlier timestamp, so this ordering can select the wrong chronological winner. |
| Per-replica counters, Lamport clocks, or hybrid logical clocks | Preserve each replica's local sequence and causal ordering when one edit is known to follow another. | Two edits made independently while offline are concurrent. Logical metadata can detect or deterministically break that tie, but cannot infer which occurred later in real time. |
| Server-assigned order or record versions | Provide a deterministic order after the service receives edits. | The service observes arrival or processing order. An offline edit uploaded later may have been made earlier, so service order cannot stand in for chronological edit order. The T4 plan explicitly forbids equating upload order with edit order. |
| Conflict-resolution UI | Lets a person choose a winner after replicas reconnect. | ADR 0003 requires automatic conflict resolution and prohibits conflict-resolution UI. This approach does not meet the accepted product contract. |

Independent offline edits have no shared observation point. If their clocks cannot be trusted, neither replica can know the real-time order when they reconnect. A deterministic resolver can preserve independent-field edits, choose the same same-field winner on every replica, and protect deletions, but those properties do not prove chronological last-edit-wins. Establishing strict chronology would require an agreed time or ordering authority with assumptions that are not established by this study. A server can order receipt; that still does not recover the chronology of edits made offline.

**T4 feasibility outcome:** complete the investigation with this conflict-semantics limitation recorded as unresolved. The study retains independent-field merging, deterministic convergence, automatic same-field resolution, deletion protection, and local availability as tested candidate properties. Production synchronization architecture and schema adoption remain blocked until the owner approves final conflict semantics.

## Durable test boundary
`PreferenceSyncStudy/PreferenceSyncStudy.swift` holds the allowlist, operation ordering, field merge, and theme-reference resolution. `CloudConfigurationDeletionStudy.swift` models deletion attempts and outcomes. `PreferenceStore/PreferenceSyncPersistenceAdapter.swift` exposes the typed persistence boundary; `PreferenceStore.swift` applies preference changes and sync bookkeeping in the same SQLite transactions because it owns the connection and the existing preference transaction. `Tests/PreferenceSyncWriter/main.swift` is a test-only executable target with child-process interruption points and a request protocol separate from the existing preference writer. Tests separate pure merge/deletion behavior (`SyncDocumentTests.swift`, `PreferenceSyncCoordinatorTests.swift`, and `CloudConfigurationDeletionTests.swift`), durable reopen behavior (`PreferenceSyncPersistenceTests.swift`), and process-death behavior (`PreferenceSyncPersistenceCrashTests.swift`).

The durable tests use a file-backed SQLite database. They reopen a fresh `PreferenceStore` after local and remote work, account/configuration participation changes, pending outbox writes, uncertain deletion state, and engine checkpoint updates. Child-process tests terminate before or after SQLite commit and reopen the same database. They verify that local preference and eligible outbox writes commit together, remote preferences and engine checkpoints commit together, and an interrupted deletion decision is either absent before commit or remains pending after a committed request. An uncertain remote result and a later retry remain scoped to the original configuration. These tests establish local SQLite recovery only. They do not perform or infer a CloudKit request.

The experimental schema remains isolated in `study_sync_*` tables with its own schema marker. It is not a production schema commitment.

## Bounded service qualification plan
Status: **NOT_RUN — separate owner authorization is required before any Apple Account or CloudKit operation.** If authorized, use a development-only container, synthetic preferences, and two independently running replicas. Record the candidate commit, OS and app builds, account and container context, local preference snapshots, outbox entries, persisted engine state, account-change events, and per-zone CloudKit results. Do not use saved domains or production data.

Exercise initial opt-in with conflicting local and cloud values, ordinary disable, independent edits on both sides while disabled, and re-enablement. Repeat with network, service, and account unavailability. Change accounts while an upload is pending and while one is in flight, then verify stale callbacks cannot complete under the new identity and no queued operation is sent to the new account without fresh consent. For deletion, stop the process around the persisted request and its acknowledgement, test uncertain and partial per-zone results, retry, race deletion with an upload, and reconnect a long-offline replica. Confirm stale work does not recreate the old zone or records; admit a new replica only through an explicit new-configuration action. Also test deleted-theme replacement and fallback, with device clocks deliberately skewed.

These checks measure behavior of the authorized development container and tested OS builds. They cannot establish a universal CloudKit guarantee beyond those observations. Report service-side stale-write rejection, zone recreation, account-notification timing, and opaque engine-state recovery as observed, failed, or unresolved for the tested environment. Remove only synthetic fixtures created for this qualification and only within the same owner authorization.

## Candidate validation

On 2026-12-05, `swift test --disable-automatic-resolution --enable-code-coverage` passed. The new `PreferenceSyncStudyTests` bundle ran 40 tests; the existing `PreferenceStoreTests`, `NativePreferencesTests`, and `BridgeControlsTests` bundles ran 44, 17, and 5 tests, respectively, with zero failures. The test log names `PreferenceSyncStudyTests.xctest`, confirming discovery of the new bundle.

`bash report-coverage.sh` exited successfully. Its report includes `PreferenceSyncStudy/CloudConfigurationDeletionStudy.swift` at 91.81% line coverage, `PreferenceSyncStudy/PreferenceSyncStudy.swift` at 92.77%, and `PreferenceStore/PreferenceSyncPersistenceAdapter.swift` at 100%. The report's total line coverage is 93.21%; distinct executable Swift lines are 2,240/2,426 (92.33%).

`Scripts/swift-tools.sh format` and `Scripts/swift-tools.sh lint` completed successfully. The tooling noted that no Swift language version is configured; that warning is present in the existing repository configuration and did not fail lint.

## Evidence labels

- Documented: stated by a primary Apple or repository source.
- Observed: measured on a named candidate or environment.
- Simulated: produced by deterministic study code or a local test double.
- Inferred: reasoned from documented behavior without direct observation.
- Unverified: evidence is not sufficient to support the claim.
- NOT_RUN: a required activity was not performed.

These labels describe the evidence for each conclusion. A local simulation does not establish behavior enforced by Apple's CloudKit service.
