# Rendering qualification and release gates

**Status:** Working draft for checkpoints A–B. The requirements and proposed corpus are reconciled below. Nothing here is a frozen protocol or an approved numeric threshold.

## 1. Purpose and ownership

Issue [#8](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) defines product-owned rendering gates and the evidence needed to qualify them. It does not declare a release pass. Issue [#9](https://github.com/danielbyon/safari-dark-mode-extension/issues/9) selects the supported OS floors. Issue [#12](https://github.com/danielbyon/safari-dark-mode-extension/issues/12) runs the approved protocol against the integrated candidate on those builds.

The plan uses the accepted rendering scope and appearance requirements in [ADR 0006](../adr/0006-website-rendering-scope.md) and [ADR 0007](../adr/0007-first-release-appearance-controls.md). [ADR 0010](../adr/0010-conditional-dark-reader-rendering-baseline.md) makes the corrected Dark Reader adaptation a conditional implementation reference. It does not impose Dark Reader or Noir parity as a release gate. A comparison is optional and must answer a specific question.

The A–B artifacts reconcile the requirements and propose a 50-site corpus. Checkpoints C–E still need to define and review the methods, budgets, accessibility/security/lifecycle coverage, and validation details. Checkpoint F requires explicit owner approval before the protocol is frozen. Checkpoint G covers validation, independent review, and draft PR preparation.

## 2. Independent product gates

Each gate is evaluated on its own. An aggregate score cannot cancel a failure in another gate.

| Gate | Pass condition | Failure rule |
|---|---|---|
| Critical product behavior | No known critical regression in the owner-approved supported scope, including unreadable primary content, broken essential controls, lost input or page state, or an authorization boundary failure. | A known in-scope P0 or P1 finding blocks qualification. Do not average it away or waive it through a good score elsewhere. |
| Rendering and resource quality | The candidate preserves website function, visual content, native-dark behavior, restoration, responsiveness, memory, sustained activity, and battery impact within owner-approved measures and budgets. | Any failed gate remains a failure. A missing or insufficiently precise instrument produces an inconclusive result, not a pass. |
| Customization and usability | Accepted scoped preferences, inheritance, field-level overrides, Use My Theme, eligible preview, and recovery behavior work as specified and remain understandable and accessible. | A user-selected low-contrast value may be permitted by the accepted rules. It does not excuse unrelated broken controls, transformed preserved media, or inaccessible recovery. |

Accessibility is a cross-cutting requirement. Qualify product-controlled code, every unmodified built-in theme, and generated adaptive output against applicable WCAG 2.2 AA criteria. Report third-party page defects separately from regressions caused by the product. Do not claim that the extension makes arbitrary third-party pages conformant.

## 3. Proposed numeric starting budgets

These values are carried forward for investigation and owner review. They are not measured product performance and are not approved release limits. Checkpoints C–D must establish instrumentation, attribution, sampling, uncertainty, and platform availability before the owner considers them at F.

| Measure | Proposed starting budget | Method still to define |
|---|---:|---|
| Active CPU | At most 1.5 incremental CPU-seconds per 30 controlled actions. | Define the action set, process boundary, paired control, sample unit, and uncertainty rule. |
| Idle CPU | At most 0.6 incremental CPU-seconds per 60 seconds, approximately 1% of one core. | Confirm that the browser and extension are otherwise idle; detect recurring renderer polling. |
| Post-disable CPU | At most 0.1 incremental CPU-seconds per 60 seconds after disable. | Define the settling interval and separate candidate work from site activity. |
| Peak memory | At most 25 MiB incremental over extension-off. | Attribute memory by process where possible and identify live renderer objects separately from allocator-retained RSS. |
| Settled memory | At most 20 MiB incremental over extension-off. | Define the settle point and matching cache/page state. |
| Renderer cleanup | Zero reachable detached renderer roots; live renderer allocations no more than 5 MiB above extension-off within 60 seconds after three enable/disable cycles. | Distinguish website-owned objects from renderer-owned objects; define the collection observation. |
| Energy | At most 5% active and 2% idle increase over a 10-minute same-device paired trace. | Validate instrument availability; define near-zero handling, noise, thermal drift, and unrelated activity. |
| Input response | P95 input-to-visible response at most 100 ms; no controlled sample above 200 ms. | Define the sampling unit, estimator, confidence method, minimum sample count, and maximum exploratory repetitions. |
| First appearance | P95 first-content delay at most 100 ms; correct appearance within 100 ms; no full-viewport wrong-theme flash; partial flash no longer than one display frame. | Define navigation and paint markers, cold/warm separation, display-frame capture, and uncertainty rule. |

For percentile gates, repeated actions in one page run are correlated. Do not treat them as independent observations or assume five to ten paired runs establish a reliable P95. The eventual decision rule must use an appropriate upper confidence bound or state that the result is inconclusive. Keep cold and warm cases separate. Never change a threshold after viewing final qualification results to turn a failure into a pass.

The historical direct-UMD observations in the [Issue #4 feasibility summary](../evidence/rendering-feasibility/final-feasibility-summary.md) are exploratory evidence only. They do not measure the integrated Safari extension and do not establish that any proposed budget passes.

## 4. Measurement and evidence contract

Every qualification record must identify the exact candidate and the conditions that can change the result:

1. Candidate commit, build or package identity, renderer revision, and relevant artifact hashes. If a comparator is used, record its product/version/build, theme, and settings separately.
2. Device and platform model, OS and Safari version/build, physical or simulated status, viewport, scale, orientation, zoom, system appearance, and site appearance.
3. Locale and region, exact final URL, page revision or visible landmark, consent state, date, cache/network condition, and logged-in status.
4. Settings, theme, rendering method, permissions, purchase-access state, Pause Everywhere state, frame/resource origins, and any unavailable instrument.
5. Raw observations, calculation method, uncertainty, severity, deviations, limitations, and links to preserved evidence.

Use these evidence labels consistently:

| Label | Meaning |
|---|---|
| DOCUMENTED | A requirement, method, or decision exists in an accepted issue, ADR, or protocol. |
| OBSERVED | A result was directly captured for the identified candidate and conditions. |
| INFERRED | A conclusion is reasoned from evidence but was not directly observed. |
| NOT_RUN | The required condition was not exercised; include the reason. |
| INCONCLUSIVE | The instrument or sample cannot distinguish a pass from a threshold violation. |

The [corpus proposal](rendering-qualification-corpus.md) defines the deterministic fixture families. Synthetic fixtures and renderer-only probes can establish controlled behavior, but they cannot establish integrated Safari behavior. Mark every unavailable platform, site, comparator, permission path, or instrument NOT_RUN; do not count it in a score.

## 5. Boundaries and downstream handoff

The protocol applies to each platform ultimately supported. It must distinguish SUPPORTED, LIMITED, UNAVAILABLE, NOT_RUN, and INCONCLUSIVE outcomes. Issue #9 owns the evidence-backed OS floors; #12 owns integrated Safari execution on those floors.

Issues [#15](https://github.com/danielbyon/safari-dark-mode-extension/issues/15), [#16](https://github.com/danielbyon/safari-dark-mode-extension/issues/16), [#17](https://github.com/danielbyon/safari-dark-mode-extension/issues/17), and [#18](https://github.com/danielbyon/safari-dark-mode-extension/issues/18) own appearance/accessibility, native-dark and stylesheet behavior, restoration/cleanup, and frame/resource authorization respectively. Issue #8 defines measures and gates for those behaviors; #12 qualifies their integrated implementation.

Issues #6 and #7 retain ownership of persistence/synchronization and StoreKit entitlement lifecycle. Issue #8 must check that unauthorized rendering or resource reads are blocked, including in preview, but it does not re-qualify account, StoreKit, or iCloud behavior. Do not change those issues' implementations or contracts as part of this plan.

The #5 T2 closeout also transfers runtime lifecycle, stale-work isolation, background wake-up, private-context, preview, frame, override, Pause Everywhere, schedule, and optional Add to Dock obligations to #12. The traceability map lists these controls and owners. Issue #8 defines the gate; it does not claim those integrated behaviors have passed.

The public corpus is a representative compatibility sample, not a substitute for deterministic fixtures. It is not a competitor leaderboard. Public pages may change or be inaccessible; retain the exact observed state and mark an unavailable comparison NOT_RUN instead of silently replacing it.

## 6. A–B disposition and next checkpoints

The 50 candidate cases and their coverage tags are in [the corpus proposal](rendering-qualification-corpus.md). Requirement ownership, evidence transfer, and the coverage matrix are in [the traceability map](rendering-qualification-traceability.md). Bootstrap facts and unresolved decisions are in the [decision log](../evidence/rendering-qualification/decision-log.md).

| Checkpoint | Status |
|---|---|
| A–B: reconcile requirements and propose representative corpus | Draft prepared; owner review remains open. |
| C: define measurement methods and bounded exploratory calibration | Not started. |
| D: settle engineering budgets and independent gates | Not started; numeric values above remain proposals. |
| E: finish accessibility, security, lifecycle, and validation traceability | Not started. |
| F: owner approval and protocol freeze | Not approved. |
| G: validation, independent review, and draft PR preparation | Not started. |
