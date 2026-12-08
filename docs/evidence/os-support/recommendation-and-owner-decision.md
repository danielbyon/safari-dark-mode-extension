# Issue #9 minimum OS recommendation and owner decision

**Owner amendments:** [approved deployment floors](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505352381); [approved transfer of the remaining T7 qualification obligations to Issue #12](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505329473).

**Decision status:** Owner-approved minimum deployment targets recorded
**Assessment date:** 2026-12-07
**Evidence record:** [Qualification record](qualification-record.md) · [Capability matrix](capability-matrix.md)

## Approved target decision

On 2026-12-07, the owner approved these v1 minimum deployment targets:

| Platform | Minimum deployment target |
|---|---:|
| iPhone | iOS 17.0 |
| iPad | iPadOS 17.0 |
| Mac | macOS 14.0 |

This records the product decision. Project deployment build settings remain unchanged. The minimum Safari version remains a separate, unapproved, and unqualified item.

## Decision rationale and capability context

1. The earlier iOS 16.0, iPadOS 16.0, and macOS 13.0 values were provisional candidates based on experimental package declarations. The preserved unsigned builds and cross-compiles at 16/13 establish historical package feasibility. They do not replace the owner-approved 17/14 product floors.
2. TCA remains the required native application architecture. Experimental packages retain TCA 1.26.2; production dependency versions remain a separate future decision. Native Observation is available at the approved floors without compatibility backports. This decision does not request dependency migration or experimental refactoring.
3. Safari 16.4 introduced constructed and adopted `CSSStyleSheet` objects. Safari 16.4 is a browser-version boundary, not an OS minor version. The exact Safari build at each approved OS floor and the renderer fallback remain unqualified; Issue #12 owns those checks.
4. ADR 0004's custom device-local schedule and Mac Safari keyboard shortcuts remain mandatory v1 behavior. The schedule keeps its start-day weekday, inclusive start, exclusive end, invalid-equal-time, daylight-saving, clock/time-zone change, resume, and site-override semantics. Mac shortcuts remain Safari-scoped and preserve the current-tab override and Pause Everywhere behavior from ADR 0002. Apple Shortcuts integration and Safari 26 customization remain optional or deferred as recorded in ADR 0004.
5. The existing Issue #6 comparison has been reconciled against the approved 17/14 floors. Its listed `CKSyncEngine`, SwiftData, and SQLiteData CloudKit wrapper requirements fit within these floors. The Core Data CloudKit and Ensembles3 paths also fit the historical 16/13 candidates but require persistence migration. The comparison selects no synchronization mechanism; PAC-07 conflict ordering remains unresolved. No further dependency investigation was initiated.
6. The Xcode 27.2 and Xcode 27.3 Beta 2 catalogs offer iOS 17.0, which is compatible with both installed Xcode versions. The runtime is not installed. No macOS 14 Safari environment has been verified.
7. L1 review and L2 deterministic verification are complete. Safari L3 and empirical L4 results remain **NOT_RUN**. The owner transferred the remaining Issue #9 L3/L4 obligations to Issue #12 on 2026-12-07.

## Runtime availability and owner actions for Issue #12

| Environment | Current finding | Qualification value and next action |
|---|---|---|
| iOS/iPadOS 17.0 Simulator | Offered in the Add Platforms catalogs for Xcode 27.2 and 27.3 Beta 2; not installed. | After separate authorization to download and install the runtime, an iPhone and iPad simulator can support functional L3 checks at the approved floor. It cannot establish physical-device behavior or L4 performance evidence. |
| macOS 14.0 Safari | No macOS Simulator. An existing UTM macOS guest has no recorded guest version. | Issue #12 can confirm whether the existing guest is macOS 14 or identify an existing Mac at the floor. A newer host does not establish macOS 14 behavior. |
| Optional Add to Dock on macOS 15+ | The current macOS 27.2.1/Safari 27.2 host meets the OS boundary. | L3 remains **NOT_RUN** and is assigned to Issue #12. Testing requires separate authorization to sign and install the extension, enable it in Safari, and grant the required extension and site permissions. This capability does not raise the macOS 14 ordinary-browsing floor. |
| Physical candidate-floor and current devices | No selected or qualified physical configurations were used. | Issue #12's equivalent integrated controls satisfy the transferred T7 obligations. Physical observations still require selected devices and authorization; the historical 48.5-minute estimate is not a separate mandatory run. |

No runtime was downloaded, no simulator or VM was provisioned, and no signing, extension installation, physical-device operation, or permission change occurred in this follow-up. These actions remain for Issue #12 under its applicable authorization gates.

## Decisions and remaining evidence

| Decision or obligation | Current state | Remaining action |
|---|---|---|
| Mac distribution route | **Mac App Store selected for v1 on 2026-12-08** | The route follows accepted ADRs 0001, 0005, and 0009. Direct distribution remains excluded unless the owner separately changes the v1 commerce and release requirements. Production signing, upload, App Review, and route-specific qualification remain **NOT_RUN**; the route does not change the macOS 14.0 runtime floor. |
| Minimum deployment targets | **APPROVED:** iOS 17.0, iPadOS 17.0, macOS 14.0 | Project build settings are unchanged. Apply them only under the separately authorized implementation work. |
| Candidate-floor Safari qualification (L3) | **NOT_RUN**; transferred to Issue #12 | Use the available iOS 17.0 simulator runtime after separate installation authorization; identify or confirm an existing macOS 14 environment; record exact Safari builds and qualify the required behaviors. |
| Optional Add to Dock qualification (L3) | **NOT_RUN**; transferred to Issue #12 | Obtain the specific signing, installation, enablement, and permission authorization before testing on macOS 15 or later. |
| Physical/empirical qualification (L4) | **NOT_RUN**; transferred to Issue #12 | Use Issue #12's equivalent integrated controls for the transferred T7 obligations. Record the applicable physical observations and limitations there. The historical 48.5-minute estimate is not a separate required run. |
| Minimum Safari version | **UNSET; NOT_RUN** | Record the Safari build paired with each tested OS and assess the 16.4 stylesheet boundary in Issue #12. |
| Synchronization mechanism | **UNRESOLVED** in the existing Issue #6 comparison | Make any architecture choice under its own owner decision. This Issue #9 floor approval adopts no sync mechanism. |
| Native observation APIs | TCA 1.26.2 architecture retained; native system Observation is available at the approved floors | No compatibility backport or dependency migration is required by this decision. Any code change remains outside this evidence update. |

## Specification reconciliation

The Issue #9 body predates the [owner-approved transfer amendment](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505329473), which supersedes the earlier statement that Issue #12 does not remove T7's responsibility to validate candidate minimums. Issue #12's equivalent integrated controls satisfy the transferred L3/L4 obligations; the empirical results remain **NOT_RUN** until recorded there. The transfer preserves the earlier rationale and does not mark Issue #9 complete.

## Approval boundary

The [owner-approved floor amendment](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505352381) records the three minimum deployment target values, and the [transfer amendment](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505329473) assigns the remaining L3/L4 obligations to Issue #12. Neither decision changes project deployment build settings, selects a synchronization architecture, or upgrades unrun qualification results.
