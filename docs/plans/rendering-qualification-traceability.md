# Rendering qualification traceability

**Status:** Working A–B map. It connects Issue #8's requirements to the proposed protocol, corpus, fixtures, and downstream owners. It does not record qualification results.

## 1. Issue #8 acceptance criteria

| ID | Requirement | Planned evidence and location | Current disposition |
|---|---|---|---|
| R1 | Define 30–50 representative websites plus deterministic fixtures for dynamic applications, native-dark pages, commerce, forms, controls, SVG, media, and authorized frames. Preserve comparator identity/settings and identical-state provenance. | [50-site proposal](rendering-qualification-corpus.md); fixture families F01–F06; candidate/platform/state fields in [the qualification plan](rendering-qualification.md). | A–B draft complete. Corpus, region, and platform coverage still need owner approval at F. No site is scored. |
| R2 | Define severity and repeatable measures for readability/contrast, function/visual breakage, media, native-dark detection, flashes, restoration, responsiveness, memory, and sustained activity. | Independent gates and evidence labels in the qualification plan; measure proposals are mapped below. | Requirements reconciled. Measurement procedures, severity rubric, sampling, and numeric limits remain for C–E and F. |
| R3 | Define independent critical, rendering/resource, and customization/usability gates. No aggregate score can hide a critical regression. | Three independent gates in the qualification plan; ownership and defect transfers in section 2. | Gate structure recorded. Owner has not approved thresholds or frozen the protocol. |
| R4 | Apply WCAG 2.2 AA to product-controlled code, unmodified built-in themes, and generated adaptive output. Attribute third-party defects separately; do not claim arbitrary third-party page conformance. | ADR 0006 and ADR 0007; fixture F06; public comparison with extension-off. | Scope is documented. Detailed test method is deferred to C–E; no conformance result is claimed. |
| R5 | Set product-owned CPU, memory, battery, responsiveness, first-paint, and flash thresholds. Comparisons are optional and decision-specific, not parity gates. | Proposed starting values in the qualification plan; historical observations in the [Issue #4 summary](../evidence/rendering-feasibility/final-feasibility-summary.md). | Values remain unmeasured proposals. C–D must resolve attribution and statistical validity before owner review. |
| R6 | Define proportionate coverage for preference resolution, activation, TCA reducers, adapters/browser integration, and real Safari/physical qualification; avoid unnecessary frameworks and brittle UI automation. Carry the T2 lifecycle and isolation obligations into #12. | Deterministic behavior in F01–F06; lifecycle handoff in section 4; platform execution handoff to #9 and #12; #15–#18 implementation owners. | Required layers and boundaries recorded. Exact coverage and actual platform execution await #9 and #12. |
| R7 | Obtain owner approval and freeze corpus, measures, thresholds, and platform coverage before final qualification; record unqualified categories and do not tune gates after results. | Checkpoint F in the qualification plan and owner-decision list in the [decision log](../evidence/rendering-qualification/decision-log.md). | Not approved. No protocol freeze or final qualification has occurred. |

## 2. Related issue ownership and transfer

| Issue | Owned decision or work | Issue #8 obligation | Evidence boundary |
|---|---|---|---|
| [#3 — Safari capabilities](https://github.com/danielbyon/safari-dark-mode-extension/issues/3) | Bounded Safari capability and lifecycle evidence. | Use only as documented context; define product gates from accepted requirements. | Probe evidence is not integrated product qualification. |
| [#4 — Rendering feasibility](https://github.com/danielbyon/safari-dark-mode-extension/issues/4) | Comparative rendering feasibility and controlled renderer findings. | Preserve failures, limitations, and NOT_RUN conditions; carry them into the new protocol without rewriting their outcomes. | Public-site Safari comparisons, comparator runs, and controlled HTTPS resource-grant conditions remain NOT_RUN where recorded. |
| [#5 — Architecture contracts](https://github.com/danielbyon/safari-dark-mode-extension/issues/5) | Feasibility architecture and contracts. | Carry the unresolved lifetime requirements into #12; closure of #5 is not a release pass. | T3-C containing-app lifetime and T3-D JavaScript-worker/profile absence remain UNVERIFIED and transferred to #12. |
| [#6 — Preference persistence and sync](https://github.com/danielbyon/safari-dark-mode-extension/issues/6) | Persistence schema, conflict/deletion behavior, and opt-in iCloud synchronization. | Test rendering against the approved resolved preference and accepted inheritance behavior. | Sync guarantees and conflict/deletion semantics belong to #6; integrated rendering effects belong to #12. |
| [#7 — StoreKit access](https://github.com/danielbyon/safari-dark-mode-extension/issues/7) | Purchase access and entitlement lifecycle, including refresh, expiry, restore, and failure. | Define a critical authorization gate: unpaid or invalid access must not authorize rendering or reads, including preview. | Account and StoreKit qualification belong to #7; integrated Safari behavior belongs to #12. |
| [#8 — Rendering qualification](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) | Product gates, corpus, measures, and owner-approved protocol. | Define and freeze the candidate-bound gates before final integrated qualification. | This draft is not a qualification pass. |
| [#9 — Minimum OS versions](https://github.com/danielbyon/safari-dark-mode-extension/issues/9) | Evidence-backed iPhone, iPad, and Mac OS floors. | Define requirements and a protocol that can be applied to every selected platform. | #9 chooses the floors; #12 runs the protocol on selected builds. |
| [#12 — Integrated qualification](https://github.com/danielbyon/safari-dark-mode-extension/issues/12) | Candidate-bound Safari lifecycle, isolation, permission, restoration, and supported-build execution. | Hand off a frozen protocol and explicit pass/fail/not-run rules. | Do not count probes, synthetic tests, or this A–B draft as integrated Safari evidence. |
| [#15 — Appearance controls](https://github.com/danielbyon/safari-dark-mode-extension/issues/15) | Scoped appearance controls, accessible rendering/recovery, preserved media, and eligible preview. | Measure readability, breakage, media fidelity, contrast, and customization/recovery. Include controlled coverage for the reported CSS-background-image anomaly. | Product implementation belongs to #15; integrated qualification belongs to #12. |
| [#16 — Native dark and stylesheet refresh](https://github.com/danielbyon/safari-dark-mode-extension/issues/16) | Per-frame native-dark preservation and stylesheet refresh behavior. | Measure false positives/negatives, unexpected transitions, flashes, and update freshness. | Safari stylesheet-refresh behavior is recorded NOT_RUN; #12 owns the integrated result. |
| [#17 — Restoration and cleanup](https://github.com/danielbyon/safari-dark-mode-extension/issues/17) | Exact restoration of website-authored state and detached renderer cleanup. | Measure restoration, responsiveness, retained memory, and sustained activity. | Safari retained-memory and collection-time results remain unmeasured; #12 owns integrated execution. |
| [#18 — Frames and resource loading](https://github.com/danielbyon/safari-dark-mode-extension/issues/18) | Independent frame/resource permission, nested imports, redirects, revocation, and fail-closed loading. | Define critical authorization gates and repeatable allow/deny controls. | Keep loader enforcement distinct from Safari transport behavior; supported-version outcomes belong to #12. |

The issue review found no owner comment that approves the final corpus, numeric budgets, or platform coverage. Workflow state is not evidence that any acceptance criterion passed.

## 3. Coverage matrix

| Requirement family | Public candidates | Controlled fixture(s) | Owner / execution stage |
|---|---|---|---|
| Long-form content, documentation, and navigation | S01–S10, S36–S40, S47–S50 | F01 | #8 defines; #12 runs |
| Commerce and product controls | S11–S15 | F01 | #8 defines; #12 runs |
| Forums and social layouts | S31–S35 | F02 | #8 defines; #12 runs |
| Dynamic DOM, CSS, stylesheet, and route changes | S10, S16–S20, S41–S45 | F02 | #16 owns refresh implementation; #12 runs |
| Site-owned native dark | S01, S21, S32 are candidates, subject to anonymous availability | F03 | #16 owns behavior; #12 runs |
| Forms, controls, focus, and semantic states | S06–S07, S11–S15, S30, S36–S42, S46 | F01, F06 | #15 owns product behavior; #12 runs |
| SVG, charts, and canvas | S18–S20, S23, S26–S30, S43, S45 | F01 | #15 owns rendering behavior; #12 runs |
| Photographs, video, artwork, and audio | S01–S05, S11–S15, S21–S25, S43, S47–S50 | F01 | #15 owns preservation/dimming; #12 runs |
| Same/cross-origin frames and resource permissions | Not dependent on a live site | F04 | #18 owns authorization; #12 runs |
| Preferences, inheritance, preview, and recovery | Public sites provide usability context, not an oracle | F05, F06 | #6 owns persistence; #15 owns appearance; #12 runs integration |
| Product-controlled accessibility | Public sites identify regressions only | F01, F06 | #15 owns appearance; #12 qualifies integrated output |
| Memory, restoration, and sustained activity | Public pages provide compatibility context | F02 plus cleanup cycles | #17 owns cleanup; #12 measures Safari behavior |
| OS and Safari version coverage | Applies across the corpus and fixtures | All fixture families | #9 selects floors; #12 runs selected builds |

Fixture family names and scope are defined once in the [corpus proposal](rendering-qualification-corpus.md). This matrix maps requirements to those families; it does not claim that fixtures exist or have run.

## 4. T2 closeout obligations handed to #12

Issue #8's accepted closeout requires the final protocol to account for lifecycle, authorization, stale work, restoration, preview, wake-up, frame/private behavior, overrides/pause, schedules, and optional browser integration. These are requirements for the integrated qualification plan, not results established by the A–B draft.

| Obligation | Gate or control to define in #8 | Owner and execution boundary |
|---|---|---|
| Runtime lifecycle, background wake-up, stale work, and document isolation | Exercise active/disabled transitions, delivery after wake-up, navigation or generation changes while work is pending, and rejection of stale or wrong-document results. | #5 owns the runtime contract; #12 tests the integrated Safari candidate. Synthetic ordering tests alone are not a Safari pass. |
| Authorization and entitlement | Verify denied, unavailable, or revoked document/resource access fails closed. Explicit preview still requires Safari permission, valid purchase access, and Pause Everywhere off. | #7 owns entitlement; #18 owns frame/resource authorization; #12 checks their integrated behavior. |
| Restoration and cleanup | Verify disable and navigation preserve the site's latest authored state, including inline value/priority collisions, and measure cleanup separately from allocator-retained RSS. | #17 owns restoration/cleanup; #12 measures integrated Safari behavior. |
| Frame and private context | Exercise independently granted and denied frames, nested frames/resources, private context, and the host site's own rules when visited top level. | #18 owns the authorization contract; #12 runs supported Safari controls and records unavailable paths. |
| Overrides, preview, and Pause Everywhere | Cover field-level inheritance, narrower overrides, Use My Theme, eligible and ineligible previews, preview discard, and pause precedence. | #6 owns stored preferences; #15 owns appearance behavior; #12 verifies integration. |
| Schedules and local-time transitions | Cover schedule boundaries, cross-midnight windows, selected weekdays, and time/zone changes on selected supported builds. | ADR 0004 records accepted schedule behavior; #9 selects OS floors; #12 qualifies each selected build. |
| Optional browser integration | Where supported, distinguish ordinary Safari tabs from standalone Add to Dock web apps and record permission/lifecycle differences. | #9 selects floors; #12 qualifies available integrations. Add to Dock support must not raise the ordinary Safari browsing floor. |

## 5. Historical evidence that must remain visible

| Evidence | Preserved status | Relevance to this protocol |
|---|---|---|
| Issue #4 corrected localhost package | Bounded local Safari feasibility observations exist. | This is not an integrated release pass and does not qualify public-site behavior. |
| Issue #4 public-site package | Public-site runs remain NOT_RUN. | Keep each site/platform cell explicit; do not fill gaps with localhost results. |
| Issue #4 competitor comparison | Competitor-only runs remain NOT_RUN where recorded. | Competitor comparisons are optional and question-specific; parity is not a release gate. |
| Issue #4 controlled accessibility, confirmed P1 gaps | Input boundaries and focus outlines fell below 3:1 in controlled samples; canvas series were below 3:1; the illustrative palette also lowered error-text and focus contrast. | #15 owns accessible output. These findings are not waived by this draft; use the canonical measurements for exact conditions and ratios. |
| Issue #4 independent appearance controls, confirmed P1 capability gap | The tested renderer API did not expose independent link color, saturation, warmth, or default-off content-image dimming. | #15 owns controls; #8 defines the release gate and #12 qualifies the integrated result. |
| Issue #4 native-dark detector, Major if adopted | A standalone detector missed a genuinely dark page using a site-owned stylesheet named darkreader and re-enabled that disabled sheet. This was not observed in the corrected integrated candidate. | #16 owns detection; #12 qualifies the implementation actually selected. |
| Issue #4 CSSOM/adopted stylesheet freshness | The corrected UMD kept stale colors after an ordinary CSSOM edit and an adopted-sheet replacement call in direct WebKit. A bounded Safari helper covered only a designated sheet; general Safari refresh remains NOT_RUN. | #16 owns refresh; #12 tests supported Safari behavior. Keep the direct-WebKit failure separate from the bounded Safari result. |
| Issue #4 restoration ownership, P2 source-review finding | If a site writes the exact inline value and priority currently held by the renderer, the old cleanup path can mistake that value for renderer-owned state. Runtime reproduction remains NOT_RUN. | #17 owns the missing regression and correction; #12 checks integrated restoration. |
| Issue #4 detached-tree retention, Major synthetic limitation | A forced-collection jsdom control retained 40 hosts, roots, and children for pristine Dark Reader and Stage C after disable. The corrected renderer did not run this control; Safari retained bytes and collection time remain NOT_RUN. | #17 owns cleanup; #8 defines resource measures; #12 measures the integrated candidate. |
| Issue #4 popup delivery | The historical delivery failure remains unresolved. A visible disabled-state check did not prove that a directly submitted enable message is rejected. | #5 owns the contract; #12 checks delivery, isolation, and recovery. |
| Issue #4 controlled HTTPS grant test | Trusted HTTPS origins were unavailable, so the approved resource-origin grant condition remains NOT_RUN. Guard rejection, loader enforcement, transport, nested imports, redirects, and revocation during a pending read remain unassessed. | #18/#12 must distinguish extension-loader refusal from Safari transport denial. |
| Issue #5 T3-C and T3-D | UNVERIFIED; transferred to #12. | Containing-app lifetime and JavaScript-worker/profile absence still require candidate-bound proof. |

Other Issue #4 closeout items, including the mixed-extension sentinel attribution, clipboard-navigation incident, and archived probe naming, remain in the [canonical feasibility record](../evidence/rendering-feasibility/final-feasibility-summary.md). This map records transfer and scope; it does not amend their outcomes.

The canonical Issue #5 T3-C/T3-D record remains in the [architecture findings](../evidence/architecture-contracts/findings.md).
