# Rendering qualification and release gates

**Status:** The [A–B checkpoint](https://github.com/danielbyon/safari-dark-mode-extension/commit/c6d484e201790906b5578eefb135060c94e5675f) is published. C–E proposals are drafted below for owner review. Nothing here is a frozen protocol or an approved numeric threshold.

## 1. Purpose and ownership

Issue [#8](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) defines product-owned rendering gates and the evidence needed to qualify them. It does not declare a release pass. Issue [#9](https://github.com/danielbyon/safari-dark-mode-extension/issues/9) selects the supported OS floors. Issue [#12](https://github.com/danielbyon/safari-dark-mode-extension/issues/12) runs the approved protocol against the integrated candidate on those builds.

The plan uses the accepted rendering scope and appearance requirements in [ADR 0006](../adr/0006-website-rendering-scope.md) and [ADR 0007](../adr/0007-first-release-appearance-controls.md). [ADR 0010](../adr/0010-conditional-dark-reader-rendering-baseline.md) makes the corrected Dark Reader adaptation a conditional implementation reference. It does not impose Dark Reader or Noir parity as a release gate. A comparison is optional and must answer a specific question.

The A–B artifacts reconcile the requirements and propose a 50-site corpus. C–E methods, budgets, and traceability are drafted for review below and in the linked corpus and traceability documents. Checkpoint F requires explicit owner approval before the protocol can be frozen. Checkpoint G covers validation, independent review, and draft PR preparation.

## 2. Independent product gates

Each gate is evaluated on its own. An aggregate score cannot cancel a failure in another gate.

| Gate | Pass condition | Failure rule |
|---|---|---|
| Critical product behavior | No known critical regression in the owner-approved supported scope, including unreadable primary content, broken essential controls, lost input or page state, or an authorization boundary failure. | A known in-scope P0 or P1 finding blocks qualification. Do not average it away or waive it through a good score elsewhere. |
| Rendering and resource quality | The candidate preserves website function, visual content, native-dark behavior, restoration, responsiveness, memory, sustained activity, and battery impact within owner-approved measures and budgets. | Any failed gate remains a failure. A missing or insufficiently precise instrument produces an inconclusive result, not a pass. |
| Customization and usability | Accepted scoped preferences, inheritance, field-level overrides, Use My Theme, eligible preview, and recovery behavior work as specified and remain understandable and accessible. | A user-selected low-contrast value may be permitted by the accepted rules. It does not excuse unrelated broken controls, transformed preserved media, or inaccessible recovery. |

Accessibility is a cross-cutting requirement. Qualify product-controlled code, every unmodified built-in theme, and generated adaptive output against applicable WCAG 2.2 AA criteria. Report third-party page defects separately from regressions caused by the product. Do not claim that the extension makes arbitrary third-party pages conformant.

### Severity and gate semantics

Use P0 for severe security, privacy, destructive-state, or systemic integrity failures; P1 for a mandatory requirement violation or substantial functionality loss; P2 for a material localized regression; and P3 for a low-impact defect. The pinned 2026.11.27 release policy makes the P0/P1 predicate non-waivable and requires correction of material in-scope P2 findings. A P3 still receives a recorded disposition. Severity describes impact; it does not change a gate result. A mandatory failed gate stays FAIL regardless of aggregate score or assigned severity.

## 3. Proposed numeric starting budgets

These values are carried forward for investigation and owner review. They are not measured product performance and are not approved release limits. Checkpoints C–D must establish instrumentation, attribution, sampling, uncertainty, and platform availability before the owner considers them at F.

| Measure | Proposed starting budget | Proposed formal estimator and observation; Tier 1 finite acceptance is defined below |
|---|---:|---|
| Active CPU | At most 1.5 incremental CPU-seconds per 30 controlled actions, or 50 ms per action on average. | Mean paired candidate-minus-off CPU time for the fixed 30-action workload. |
| Idle CPU | At most 0.6 incremental CPU-seconds per 60 seconds, approximately 1% of one core. | Mean paired CPU-time increase in a quiet 60-second window. |
| Post-disable CPU | At most 0.1 incremental CPU-seconds per 60 seconds after disable, approximately 0.17% of one core. | Wait 60 seconds after disable, then compare matched 60-second quiet windows. |
| Peak memory | At most 25 MiB incremental over extension-off. | 95th percentile of paired per-run peak process-footprint differences. |
| Settled memory | At most 20 MiB incremental over extension-off. | 95th percentile of paired process-footprint differences after 10 minutes idle. |
| Renderer cleanup | Zero reachable detached renderer roots; live renderer allocations no more than 5 MiB above extension-off within 60 seconds after three enable/disable cycles. | Check reachability in the controlled fixture and the 95th percentile of paired live-allocation differences. |
| Active energy | At most 5% increase in the selected same-device energy or power proxy over a 10-minute paired trace. | Geometric mean of paired on/off ratios from a repeatable, attributable measure. Record units and instrument; do not report a relative power-impact score as joules or battery-energy percentage. |
| Idle energy | At most 2% increase in the selected same-device energy or power proxy over a 10-minute paired trace. | Geometric mean of paired on/off ratios from a repeatable, attributable measure. Record units and instrument; do not report a relative power-impact score as joules or battery-energy percentage. |
| Input response | P95 input-to-visible response at most 100 ms; no controlled sample above 200 ms. | One preselected event per independent block; exact order-statistic bounds on 100 matched blocks. |
| First appearance | P95 first-content delay at most 100 ms; correct appearance within 100 ms in every measured block; no full-viewport wrong-theme flash; partial flash no longer than one display frame. | Record first-content and first-correct-theme timestamps separately. Apply the P95 bounds to first content; enforce correct-theme and flash limits in every block. |

These values are proposals pending measurement and owner approval. The CPU limits correspond to 50 ms of incremental CPU time per active action, about 1% of one core while idle, and about 0.17% after disable. Review the memory and timing values against the selected platform floors. Do not change thresholds after confirmatory results are seen.

The tiered protocol below changes execution depth, not these numeric budgets. A finite-workload contract and a population-percentile contract answer different questions; adopting the finite contract for release acceptance requires explicit owner approval at F.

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

### Instruments by platform

| Platform | Primary instruments and alternatives | Attribution limits |
|---|---|---|
| macOS Safari | Use [Web Inspector](https://developer.apple.com/documentation/safari-developer-tools/web-inspector) timelines for page CPU activity, JavaScript, layout, rendering, and memory. Use [Instruments CPU profiling](https://developer.apple.com/documentation/xcode/addressing-cpu-bottlenecks?changes=_2), [Allocations and Leaks](https://developer.apple.com/documentation/xcode/gathering-information-about-memory-use), and [Activity Monitor](https://support.apple.com/guide/activity-monitor/actmntr43697/mac) for process CPU and memory. [Apple's `powermetrics` guidance](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/PrioritizeWorkAtTheTaskLevel.html) supports task and CPU scheduling context. | Web Inspector describes page activity. Instruments and Activity Monitor describe selected processes. Activity Monitor Energy Impact is a relative indicator. `powermetrics` supplies no per-tab physical-energy attribution, so these tools cannot establish a per-extension watt or joule budget. |
| Physical iPhone or iPad | Use [Safari Web Inspector](https://developer.apple.com/documentation/safari-developer-tools/develop-menu) and Instruments when the supported OS and Xcode can attach to the relevant Safari process. [Power Profiler](https://developer.apple.com/documentation/xcode/measuring-your-app-s-power-use-with-power-profiler) is available for iPhone on iOS 26 or later and iPad on iPadOS 26 or later. [Energy Log](https://developer.apple.com/library/archive/documentation/AnalysisTools/Conceptual/instruments_help-collection/) is an older Instruments option where the selected OS and Xcode still expose it. | Verify that the trace exposes the Safari extension's work. A Safari host trace alone is a whole-host result. Power Profiler subsystem tracks are comparable only on the same device model and do not prove extension-level attribution when Safari work is inseparable. |
| Simulator | Use Web Inspector and Instruments for controlled functional, CPU, and allocation observations. | Simulator results do not qualify physical-device power, battery, or thermal behavior. Record energy as NOT_RUN for simulator-only evidence. |

For iOS and iPadOS 26 or later, Apple describes Power Profiler's overall system track as battery-energy use per hour and its app/extension tracks as subsystem power impact. Selecting All Processes yields system metrics only; charging yields a zero overall-system reading. Record energy windows on battery and use an on-device trace when host attachment would change idle or sleep behavior. Power-impact scores are relative units, not joules. These tool descriptions establish capability, not this candidate's precision or Safari-extension attribution. Apple's [Web Inspector performance guide](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/Web_Inspector_Tutorial/EnhancingyourWebpagesPerformance/EnhancingyourWebpagesPerformance.html) warns that recording more timelines can affect page performance, so measure recording overhead during calibration.

### Resource attribution boundary

Before each run, map the Safari UI process, the WebContent process hosting the measured document, the extension or background process, and any helper that performs candidate work. Record each process ID and role for the trace. Sum each relevant process once; do not add a parent total to totals that already include its children. Include work that moves between the mapped processes.

Pair extension-off and candidate-on runs on the same page or fixture, state, device, build, and action sequence. Report the off value and the paired difference. When page JavaScript and extension code share a WebContent process, the difference is candidate-associated load for that controlled page, not a direct measurement of extension-only CPU. Use the same boundary for memory. Report process footprint separately from live heap allocations and detached-object reachability. If the process boundary cannot be mapped, mark the affected resource gate INCONCLUSIVE.

### Sampling and uncertainty

A block is one independently reset, matched extension-off/on session on the same platform, device, page or fixture, state, and workload. Randomize arm order, reset between arms, and preserve raw observations. A latency sample is one preselected event per arm. Repeated actions in one session are correlated; use them as diagnostics or treat the whole session as one block. Define cold as the first scored navigation after a fresh Safari process and standardized cache state. Define warm as a scored 30-action workload after a fixed, unscored warm-up. Record which caches were retained.

The proposal has three execution tiers. The corpus weights and exact finite workload remain owner decisions. No tier may claim coverage outside the workload or statistical population it actually samples.

| Tier | Use | Workload and decision scope |
|---|---|---|
| 0. Routine deterministic controls | Catch repeatable regressions during ordinary development. | Use F01 for three paired cold first-content and 60-second idle CPU repeats. Use F02 for three paired warm 30-action CPU/input and post-disable cleanup repeats; record peak footprint on both. In each candidate-on cleanup arm, perform three enable/disable cycles, check detached-root reachability and live allocations at 60 seconds after the final disable, then compare matched 60-second quiet CPU windows. Run one paired behavioral smoke pass each on F03–F06 for native-dark transitions, frame permissions, preference resolution, and accessible recovery. These controls are regression signals only; they cannot establish a release pass or a population percentile. |
| 1. Bounded integrated platform run | Check a predeclared finite workload on each owner-selected platform/configuration. | Proposed suite: ten fixed public/fixture cases, including F02, each with one paired cold and warm block. Record latency and peak process footprint for each. On one predeclared case, run three 10-minute active-energy pairs and three 10-minute idle-energy pairs; record settled memory at the end of the idle windows. Run three paired post-disable CPU/cleanup observations on F02. In each candidate-on arm, perform three enable/disable cycles, check reachability and allocations at 60 seconds after the final disable, then measure CPU over a matched 60-second quiet window; use the same post-disable timing for the off arm. Report every result. This can support only finite-workload acceptance if the owner approves that contract at F. |
| 2. Expanded statistical investigation | Resolve a specific decision that needs a population estimate or uncertainty bound. | Sample independently from an owner-approved weighted corpus mix, with cold and warm strata separate. Use the formal percentile and resource methods below only when the question justifies their cost. |

**Finite-workload acceptance.** The finite contract evaluates only the fixed cases, devices, builds, states, and observed runs in the approved suite. Proposed acceptance uses the existing numeric limits: maximum observed latency and peak/settled memory deltas for the named cases; zero reachable detached renderer roots and no more than 5 MiB of excess live allocations within 60 seconds after three cleanup cycles; the paired mean CPU delta for the fixed action set; the paired geometric-mean energy ratio for the finite 10-minute windows; and every per-block first-content, correct-theme, and flash ceiling. A mandatory behavior failure fails its gate. A pass says those named observations met the limits; it provides no confidence statement about unobserved runs, other pages, or a broader web population. The finite statistics differ from P95 acceptance and need explicit owner approval.

**Population-percentile acceptance.** This estimates P95 only for an owner-approved sampling distribution, such as a weighted mix of the frozen corpus. It does not establish a percentile for all websites. Each draw must be independent under the declared design; a repeated action within one session is not another independent sample. For n=100, let X_(r) be the rth one-based order statistic and K the number of observations at or below population P95; under independent draws from a continuous distribution, K~Binomial(100, 0.95). Then P(X_(90) <= P95 <= X_(99)) = P(90 <= K <= 98) = 95.1446% per predeclared cell. The point estimate is nearest-rank X_(95), and the interval's upper endpoint X_(99) alone has 96.2919% one-sided coverage. These figures do not provide simultaneous coverage across platforms or cells. A cheaper one-sided 95/95 upper tolerance bound uses n=59 and the sample maximum, with coverage 1 - 0.95^59 = 95.1505% under the same sampling assumptions. That bound is sensitive to one high observation. See [NIST's percentile and order-statistic reference](https://www.itl.nist.gov/div898/handbook/prc/section2/prc262.htm) and [Helsel and Hirsch's USGS statistical guide, hosted by EPA](https://www.epa.gov/sites/default/files/2015-06/documents/statguide.pdf#page=97).

Use a separate calibration-only pilot to select and preregister a fixed confirmatory sample size before collecting confirmatory data: 30, 40, 50, or 60 paired blocks for CPU, and 20, 30, or 40 independent 10-minute pairs per energy condition. Keep pilot data out of the confirmatory sample. Do not inspect confirmatory interval widths and add blocks to the same cohort. If the pilot cannot support a precision estimate, preselect the largest allowed sample or leave the statistical result NOT_RUN until a separate design is available. For CPU means, use paired candidate-minus-off differences and a two-sided 95% BCa bootstrap interval, resampling whole blocks with 10,000 replicates. For active and idle energy separately, calculate the geometric mean of paired on/off ratios and use a two-sided 95% Student-t interval for the mean log ratio, then back-transform the endpoints. If log ratios materially violate the interval's assumptions, report INCONCLUSIVE. Require the CPU interval half-width to be no greater than 25% of the proposed budget and the energy interval half-width to be no greater than 1.25 percentage points for active energy or 0.5 points for idle energy. If the target is missed at the preregistered sample size, report INCONCLUSIVE. A larger sample requires a new preregistered cohort or an owner-approved sequential method with valid coverage; ordinary fixed-sample intervals do not support optional stopping. Keep brightness, network, power source, and background activity fixed; alternate run order. Invalidate a pair only for a predeclared condition, such as a recorded thermal-state transition. Paired comparisons preserve the within-block match; see [NIST Technical Note 2106](https://nvlpubs.nist.gov/nistpubs/TechnicalNotes/NIST.TN.2106.pdf#page=30) and [Kalibera and Jones on benchmark variation](https://kar.kent.ac.uk/33611/45/p63-kaliber.pdf).

Do not report statistical confidence from Tier 0, from Tier 1, or from fewer than the sample count required by the selected method. Exclude a block only for a predeclared validity failure, such as a lost trace, failed fixture load, or documented system interruption. Record the reason before reviewing its measured value, preserve the raw block, and replace it in the same stratum. Never remove a run because its result is an outlier. If the owner requires simultaneous confidence across cells, choose and record the correction before freeze.

### Expected execution cost

These are planning estimates per platform/configuration cell, not observed durations. One cell means one device model, OS/Safari build, candidate build, locale, and measurement setup. Estimates count acquisition time only and exclude instrument setup, charging, analysis, and the separate 50-site compatibility walk. They assume a cold paired block takes 3.5 minutes (90 seconds per arm plus a 30-second reset), a warm or 60-second control pair takes 2.5 minutes, a post-disable cleanup pair takes 5 minutes (a 60-second wait and 60-second CPU window per arm, a 30-second reset, and a 30-second allowance for three enable/disable cycles), and a 10-minute energy pair takes 25 minutes (10 minutes per arm plus five minutes for reset/stabilization). The cleanup-cycle allowance is an estimate and remains uncalibrated.

| Run set | Cold/warm latency | Energy and idle CPU | CPU, cleanup, and smoke | Approximate total |
|---|---:|---:|---:|---:|
| Tier 0 controls | Three cold pairs: 10.5 min | Three 60-second idle CPU pairs: 7.5 min | Three warm pairs: 7.5 min; three post-disable cleanup pairs: 15 min; four F03–F06 smoke pairs: 10 min | About 51 min |
| Tier 1, added to Tier 0 | Ten cold and ten warm pairs: 60 min | Three active and three idle energy pairs: 150 min | Three post-disable CPU/cleanup pairs: 15 min; cold/warm and energy pairs also collect CPU and memory observations | 3 h 45 min |
| Tier 1, cumulative | Tier 0 plus Tier 1, assuming no runs can be shared |  |  | About 4 h 36 min |
| Tier 2 lower-cost formal design | 59 cold and 59 warm pairs: 5 h 54 min | 20 active and 20 idle pairs: 16 h 40 min | 30 post-disable cleanup pairs: 2 h 30 min; add 10–40 idle CPU-only pairs as needed: 25–100 min | About 25 h 29 min to 26 h 44 min |
| Tier 2, 100-block percentile design | 100 cold and 100 warm pairs: 10 h | 20–40 active and 20–40 idle pairs: 16 h 40 min–33 h 20 min | 30–60 post-disable cleanup pairs: 2 h 30 min–5 h; add 10–20 idle CPU-only pairs as needed: 25–50 min | About 29 h 35 min–49 h 10 min |

The 59-block design uses the sample maximum for the one-sided 95/95 P95 upper tolerance bound. The n=100 design uses the X90–X99 interval. Warm latency pairs can also supply active CPU observations, and idle energy pairs can supply idle CPU observations only when the workload, process boundary, and sampling unit match. The estimates include the additional idle CPU pairs needed to reach at least 30 observations. If measurements cannot share a block, add 2.5 minutes per CPU-only idle pair, 3 minutes per post-disable cleanup pair, or 2.5–3.5 minutes per other paired block. A full rerun costs the same as its tier; replacing one invalid sample costs the duration for that pair type. A corrected build starts a new run and does not replace a recorded failure.

If all calibration conditions use the upper proposal of ten paired blocks, the assumed acquisition ceiling is about 10 h 10 min per platform/configuration: ten cold, ten warm, ten active-energy, ten idle-energy, and ten post-disable cleanup pairs. Compatible CPU and memory readings may share those blocks. This ceiling is not a claim that calibration is adequate; the candidate has no empirical calibration yet. Multiply each per-cell estimate by the number of platform/configuration cells selected after #9. Insufficient calibration remains NOT_RUN or INCONCLUSIVE; it does not justify relaxing a limit.
### Decision rules and severity

Each required gate and platform/configuration cell receives its own result. Do not average a failure against a passing result elsewhere.

| Measure | PASS | FAIL | INCONCLUSIVE |
|---|---|---|---|
| Finite-workload latency or memory | Every required finite case meets the unchanged numeric budget under its predeclared finite statistic; hard per-block limits also pass. | Any valid measured case exceeds its budget or breaches a hard limit. | A required case is missing, invalid, or cannot be attributed. No population confidence is implied. |
| Renderer cleanup | All three cleanup observations show zero reachable detached roots and no more than 5 MiB of excess live renderer allocations within 60 seconds after three enable/disable cycles. | Any valid observation finds a reachable detached root or exceeds the 5 MiB limit. | The F02 fixture, reachability check, allocation measure, or 60-second observation is unavailable or invalid. |
| Formal P95 latency or memory, n=100 | The upper endpoint X99 is at or below the approved budget. | The lower endpoint X90 is above the budget, or a hard ceiling is breached. | The X90–X99 interval crosses the budget, the sample is short, or validity is unresolved. The interval has about 95.14% coverage per cell, not across multiple cells. |
| Formal P95 latency, n=59 | The sample maximum is at or below the budget, giving a one-sided 95/95 upper tolerance bound under the approved independent sampling design. | The exact one-sided 95% lower confidence bound on the exceedance probability is above 5%. | Neither bound supports PASS or FAIL, sample assumptions fail, or measurement is invalid. |
| First-content delay | Finite contract: every observed block is at most 100 ms. Formal contract: the P95 upper bound is at most 100 ms. Correct theme appears within 100 ms in every block; flash limits pass. | The approved finite or formal criterion fails, or a per-block correct-theme or flash limit is breached. | The relevant finite case or statistical sample is incomplete, bounds cross 100 ms, or timing evidence is invalid. |
| CPU mean | Finite contract: the fixed-workload paired mean is at or below the unchanged budget. Formal contract: the 95% interval upper endpoint is at or below budget and the precision target is met. | The finite mean exceeds budget, or the formal interval lower endpoint is above budget. | The interval crosses budget, sample/precision is insufficient, or process attribution is unresolved. |
| Active energy | Finite contract: the fixed-window paired geometric mean is at or below 1.05. Formal contract: the 95% interval upper endpoint is at or below 1.05 and precision is at most 1.25 points. | The finite ratio exceeds 1.05 or the formal interval lower endpoint exceeds 1.05. | Attribution, baseline repeatability, validity, or required precision is unresolved. |
| Idle energy | Finite contract: the fixed-window paired geometric mean is at or below 1.02. Formal contract: the 95% interval upper endpoint is at or below 1.02 and precision is at most 0.5 points. | The finite ratio exceeds 1.02 or the formal interval lower endpoint exceeds 1.02. | Attribution, baseline repeatability, validity, or required precision is unresolved. |
| Required behavior | Every required path is observed and no blocking defect is found. | A reproducible mandatory behavior failure is found. | A required path is NOT_RUN or the evidence cannot resolve behavior. |

Under either contract, any FAIL makes the corresponding overall gate FAIL. Overall PASS requires every required gate and platform/configuration cell to pass. If none fails but a required result is NOT_RUN or INCONCLUSIVE, overall status is INCONCLUSIVE. A finite-workload PASS applies only to its listed cases and observed conditions; it does not imply a population P95.

Classify impact as P0 for severe security, privacy, destructive-state, or systemic integrity failures; P1 for mandatory requirement violations or substantial functionality loss; P2 for material localized regressions; and P3 for low-impact defects. Under the pinned 2026.11.27 release policy, any in-scope P0/P1 predicate is non-waivable and material in-scope P2 findings require correction. A mandatory failed gate remains FAIL regardless of score or severity. Preserve NOT_RUN, INCONCLUSIVE, UNQUALIFIED, and UNATTRIBUTED as evidence dispositions, not severities.

### Calibration evidence and limits

No integrated Safari instrumentation calibration or repeatability study has been run. The [Issue #4 direct-UMD evidence](../evidence/rendering-feasibility/final-feasibility-summary.md) remains the only numerical starting point: active CPU changed from 0.56 to 1.75 CPU-seconds (+1.19), idle CPU from 0.02 to 1.25 CPU-seconds (+1.23), and WebContent RSS from 137.8 to 154.9 MiB (+17.1 MiB). The old jsdom renderer retained 40 detached roots. These results concern earlier direct-UMD candidates. They provide no calibration for the current renderer, an integrated Safari extension, or the proposed limits. The corrected renderer's Safari memory behavior remains NOT_RUN.

Before confirmatory runs, perform up to 10 calibration blocks per instrument and condition. Record instrument-on overhead and repeatability against the relevant budget. Use a metric for qualification only when the 95% repeatability interval and measured overhead are each below 25% of its budget; otherwise use a lower-overhead method or mark the gate INCONCLUSIVE. Keep calibration runs outside the confirmatory sample. Apple tool documentation supports the instrument capabilities listed above; it supplies no calibration data for this candidate.

The [corpus proposal](rendering-qualification-corpus.md) defines the deterministic fixture families. Synthetic fixtures establish controlled behavior. Integrated Safari behavior requires Safari execution. Mark every unavailable platform, site, comparator, permission path, or instrument NOT_RUN; do not count it in a score.

## 5. Boundaries and downstream handoff

The protocol applies to each platform ultimately supported. It must distinguish SUPPORTED, LIMITED, UNAVAILABLE, NOT_RUN, and INCONCLUSIVE outcomes. Issue #9 owns the evidence-backed OS floors; #12 owns integrated Safari execution on those floors.

Issues [#15](https://github.com/danielbyon/safari-dark-mode-extension/issues/15), [#16](https://github.com/danielbyon/safari-dark-mode-extension/issues/16), [#17](https://github.com/danielbyon/safari-dark-mode-extension/issues/17), and [#18](https://github.com/danielbyon/safari-dark-mode-extension/issues/18) own appearance/accessibility, native-dark and stylesheet behavior, restoration/cleanup, and frame/resource authorization respectively. Issue #8 defines measures and gates for those behaviors; #12 qualifies their integrated implementation.

Issues #6 and #7 retain ownership of persistence/synchronization and StoreKit entitlement lifecycle. Issue #8 must check that unauthorized rendering or resource reads are blocked, including in preview, but it does not re-qualify account, StoreKit, or iCloud behavior. Do not change those issues' implementations or contracts as part of this plan.

The #5 T2 closeout also transfers runtime lifecycle, stale-work isolation, background wake-up, private-context, preview, frame, override, Pause Everywhere, schedule, and optional Add to Dock obligations to #12. The traceability map lists these controls and owners. Issue #8 defines the gate; it does not claim those integrated behaviors have passed.

The public corpus is a representative compatibility sample, not a substitute for deterministic fixtures. It is not a competitor leaderboard. Public pages may change or be inaccessible; retain the exact observed state and mark an unavailable comparison NOT_RUN instead of silently replacing it.

## 6. Checkpoint status and next steps

The 50 candidate cases and their coverage tags are in [the corpus proposal](rendering-qualification-corpus.md). Requirement ownership, evidence transfer, and the coverage matrix are in [the traceability map](rendering-qualification-traceability.md). Bootstrap facts and unresolved decisions are in the [decision log](../evidence/rendering-qualification/decision-log.md).

| Checkpoint | Status |
|---|---|
| A–B: reconcile requirements and propose representative corpus | Published as commit `c6d484e201790906b5578eefb135060c94e5675f`; owner review remains open. |
| C: define measurement methods and bounded exploratory calibration | Tiered methods, instruments, and execution-cost estimates are drafted above. Empirical calibration and qualification have not run. |
| D: settle engineering budgets and independent gates | Numeric budgets remain unchanged proposals. Finite-workload versus population-percentile acceptance and the severity mapping require owner review. |
| E: finish accessibility, security, lifecycle, and validation traceability | Traceability proposal is in the [checkpoint E map](rendering-qualification-traceability.md). Historical T3-C/T3-D and Issue #4 statuses remain unchanged. |
| F: owner approval and protocol freeze | Not approved. |
| G: validation, independent review, and draft PR preparation | Not started. |
