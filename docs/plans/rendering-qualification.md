# Rendering qualification and release gates

**Status:** The [A–B checkpoint](https://github.com/danielbyon/safari-dark-mode-extension/commit/c6d484e201790906b5578eefb135060c94e5675f) is published. The owner approved corpus v1, its locale and logged-out workflows, equivalent-coverage replacement rules, tiered finite-workload qualification, local-wall-time DST behavior, severity classes, independent correctness gates, and physical qualification scope. This C–E candidate records the measurement-first sequence. Predetermined numerical budgets were rejected; evidence-backed budgets remain pending. The protocol is not frozen, and integrated qualification has not run.

## 1. Purpose and ownership

Issue [#8](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) owns the measurement protocol and correctness gates and can be completed before production renderer implementation. Issue [#9](https://github.com/danielbyon/safari-dark-mode-extension/issues/9) owns evidence-backed platform-floor recommendations and outstanding qualification gaps. Issue [#12](https://github.com/danielbyon/safari-dark-mode-extension/issues/12) owns remaining integrated characterization, the later owner approval and freeze of evidence-backed performance budgets, and final confirmatory qualification on the selected builds.

The plan uses the accepted rendering scope and appearance requirements in [ADR 0006](../adr/0006-website-rendering-scope.md) and [ADR 0007](../adr/0007-first-release-appearance-controls.md). [ADR 0010](../adr/0010-conditional-dark-reader-rendering-baseline.md) makes the corrected Dark Reader adaptation a conditional implementation reference. It does not impose Dark Reader or Noir parity as a release gate. A comparison is optional and must answer a specific question.

The A–B artifacts reconcile requirements and record corpus v1. This plan defines measurement methods and the performance-budget approval sequence; the corpus and traceability details are in the linked documents. The protocol and correctness gates are not frozen. Performance budgets remain pending until integrated characterization informs a later owner decision. Proposed issue amendments are recorded in the decision log and have not been applied to GitHub.

## 2. Independent product gates

Each gate is evaluated on its own. An aggregate score cannot cancel a failure in another gate.

| Gate | Pass condition | Failure rule |
|---|---|---|
| Critical product behavior | No known critical regression in the owner-approved supported scope, including unreadable primary content, broken essential controls, lost input or page state, or an authorization-boundary failure. | An in-scope P0 or P1 blocks qualification. A material in-scope P2 requires correction. A failed mandatory gate stays failed regardless of aggregate results. |
| Rendering and resource quality | The candidate preserves website function, visual content, native-dark behavior, and restoration. Measure responsiveness, memory, sustained activity, and energy as specified below. | Correctness failures remain gate failures. Performance observations are characterization evidence only until the owner approves budgets and freezes them before a separate confirmatory run. An unmeasurable or unattributable result is not a performance pass. |
| Customization and usability | Accepted scoped preferences, inheritance, field-level overrides, Use My Theme, eligible preview, and recovery behavior work as specified and remain understandable and accessible. | A user-selected low-contrast value is permitted under the accepted rules. It does not excuse unrelated broken controls, altered preserved media, or inaccessible recovery. |

Accessibility is a cross-cutting requirement. Qualify product-controlled code, every unmodified built-in theme, and generated adaptive output against applicable WCAG 2.2 AA criteria. Report third-party page defects separately from regressions caused by the product. Do not claim that the extension makes arbitrary third-party pages conformant.

### Severity and gate semantics

Use P0 for severe security, privacy, destructive-state, or systemic integrity failures; P1 for a mandatory requirement violation or substantial functionality loss; P2 for a material localized regression; and P3 for a low-impact defect. The pinned 2026.11.27 release policy makes the P0/P1 predicate non-waivable and requires correction of material in-scope P2 findings. Record a disposition for P3 findings. Severity describes impact; it does not change a gate result. A mandatory failed gate remains failed regardless of aggregate score or assigned severity.

## 3. Measurement-first performance qualification

The owner rejected predetermined numerical performance budgets. The earlier values are retained only as rejected historical proposals in the [decision log](../evidence/rendering-qualification/decision-log.md); they are not targets, instrument-validity criteria, or acceptance limits. This decision defers numerical performance acceptance only. It does not defer correctness, accessibility, authorization, privacy, media preservation, restoration, lifecycle, customization, or inheritance requirements. A real hang, broken interaction, known cleanup defect, or other established product failure remains a failure under its applicable correctness gate.

| Stage | Owner and work | Result |
|---|---|---|
| 1. Freeze protocol and correctness gates | Issue #8 defines the approved corpus, finite Tier 1 workloads, instruments, observation methods, provenance, validity rules, bounded sampling and escalation, and correctness gates. This work does not depend on production renderer implementation. | A frozen method and correctness contract; no performance target or performance pass/fail. |
| 2. Characterize implemented behavior | Issue #12 measures the integrated candidate on applicable platform/build configurations. Eligible implementation slices may supply earlier candidate-bound characterization evidence. | Absolute measurements, paired extension-off/candidate values and deltas, variability, platform differences, user-visible consequences, and limitations. Characterization is evidence collection, not a qualification pass. |
| 3. Present results and gaps | Issue #12 presents the evidence package. Issue #9 owns evidence-backed platform-floor recommendations and outstanding qualification gaps. | Owner review of observations, uncertainty, attribution, and product-quality implications. |
| 4. Derive and approve budgets | The owner derives budgets from observed results and product-quality considerations, then explicitly approves and freezes the values and acceptance rules. Issue #12 records and executes the decision. | A versioned budget, rationale, metric definitions, platform scope, and decision rules. |
| 5. Confirmatory qualification | Issue #12 collects a new, preregistered data set after the budget freeze and applies the frozen performance gates. | PASS, FAIL, or INCONCLUSIVE for each applicable performance gate. Characterization data cannot be retroactively used as confirmatory results. |

Preserve earlier candidate-bound correctness evidence when the candidate and conditions still apply. Keep characterization measurements separate from confirmatory performance data. The protocol and correctness gates may be frozen after review while numerical budgets remain pending; freezing the protocol must not imply that budgets are approved.

The historical direct-UMD observations in the [Issue #4 feasibility summary](../evidence/rendering-feasibility/final-feasibility-summary.md) are exploratory evidence. They do not measure the integrated Safari extension and do not set a performance budget.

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
| INCONCLUSIVE | The instrument or sample cannot resolve the observation, its attribution, or the uncertainty needed for the stated analysis. |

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

A block is one independently reset, matched extension-off and candidate-on session on the same device, OS/Safari build, page or fixture, state, and workload. Randomize arm order, alternate which arm runs first across blocks, restore the same anonymous profile seed, and preserve raw observations. Record absolute off/on values and the paired candidate-associated difference. Do not sum parent and child process totals twice.

Cold means the first scored navigation after a fresh Safari process and the predeclared clean test-profile/cache state. Warm means one unscored load and settle period followed by the case's fixed action sequence with its cache state recorded. A repeated event inside one session is not an independent block. The finite case set does not require statistical corpus weights.

Tier 1 uses the following ten cases from the owner-approved corpus and fixtures. The case IDs, URLs, native theme, consent state, exact result or content landmark, fixture revision, and action order must be recorded in the run manifest before measurement.

| Case | Prepared state and fixed action sequence |
|---|---|
| S01 Wikipedia, pinned Pizza revision | Logged out; select the same site-owned appearance for both arms. Load the pinned revision, read the lead, open the identified illustration, follow the History section anchor, and return to the lead. |
| S06 MDN input reference | Logged out; hold the site-owned appearance constant. Load the input reference, navigate to the Input types landmark, focus the first documented control, then return to the landmark. |
| S13 Amazon USB-C charger search | Logged out; record the first visible result and its product URL before the pair. Load the search, open that same product, inspect its image and options, and return. Do not add to a cart, sign in, or enter delivery information. |
| S19 Bing weather search | Logged out; record the date, query, and visible result landmarks. Load the query, open the first recorded result, and return to the results page. |
| S20 DuckDuckGo privacy search | Logged out at the existing dark-theme URL. Record the rendered theme, inspect the first results, open the first recorded result, and return. |
| S28 Target coffee search | Logged out; record the first visible result and product URL before the pair. Load the search, open that product, inspect its image and options, and return. Do not sign in or start checkout. |
| S31 Stack Overflow sorted-array question | Logged out. Load the fixed question, inspect the question and code, navigate to the first answer, focus a control, and return to the question. Do not vote or post. |
| S39 W3Schools public YouTube iframe | Load the public example, scroll to the embedded player, verify that its frame and controls appear, focus Play, and leave playback stopped. |
| F01 fixed content and controls | Load the frozen fixture revision. Focus and submit the seeded test form, change its select and checkbox, open and close its details control, and scroll to the fixed content image and media. Record the resulting semantic states and media bounds. |
| F02 mutation and route fixture | Load the frozen fixture revision. Run six identical cycles, each containing: change the seeded text and child element; replace the fixture stylesheet; mutate and restore the shadow-root child; change the SPA route or fragment; and restore the cycle baseline. This is 30 scripted actions. |

Each case receives three independent paired cold blocks and three independent paired warm blocks. Tier 1 therefore provides per-case observations and a small repeatability range, not a population percentile or statistical confidence claim. For each case and condition, retain all values and report the median, minimum, maximum, and range of the paired differences. Do not pool different pages into a weighted statistic. The separate 50-site compatibility walk remains required for site coverage and is not included in these ten performance cases.

For every cold and warm block, capture navigation and action timestamps, first content, first stable correct appearance, any wrong-theme frame and its observed duration, each preselected input-to-visible response, process CPU, peak process footprint, and relevant allocation observations. A wrong final theme, lost primary content, broken action, unauthorized rendering/read, or observed hang is a correctness result. Timing and flash duration are characterization measurements until the owner freezes performance budgets.

Use a 90-second per-navigation and 30-second per-scripted-action watchdog only to keep the harness bounded. These are harness safety limits, not product budgets. If the candidate reaches a watchdog while the matched baseline completes, preserve the trace and treat an actual hang or broken required action under the correctness gate; do not label it a performance pass. If the page or baseline itself is blocked or unstable, preserve the original case as NOT_RUN or INCONCLUSIVE and use only a preapproved reserve for coverage.

For active and idle energy characterization, use S13 in three matched 10-minute pairs per condition. The active window repeats the recorded warm sequence once per minute without reloading or purchasing; the idle window sends no input after the same page state has settled. Capture absolute energy or power readings, the paired difference, and the on/off ratio. Capture CPU by window and settled process footprint at the end of each idle window. Keep device model, brightness, network, battery/power condition, and background activity matched. If the instrument reports only a relative score, retain it as a diagnostic proxy unless its relationship to the intended energy measure has been validated.

For post-disable cleanup characterization, use F02 for three paired observations. In the candidate arm, perform three enable/disable cycles, wait 60 seconds after the final disable, then capture reachability and live-allocation state and record CPU during the next 60-second quiet window. Use the same timing in the off arm. Zero reachable detached roots and exact restoration of captured site-owned state remain correctness requirements. Record allocation and process-footprint amounts without applying any allocation limit from the rejected proposals.

Tier 2 is an optional, separately justified statistical study. It is not required for finite-workload characterization or acceptance. For a population-percentile question, the owner must first define the target population and any sampling weights; keep cold and warm strata separate. With n=100 independent continuous draws, the one-based order-statistic interval X_(90) through X_(99) covers the population P95 when 90 through 98 observations fall at or below P95, about 95.1446% per predeclared cell. X_(99) alone has about 96.2919% one-sided coverage. The n=59 sample maximum gives about 95.1505% one-sided 95/95 coverage. These intervals describe the selected sampling distribution only and give no simultaneous coverage across cells. See [NIST's percentile and order-statistic reference](https://www.itl.nist.gov/div898/handbook/prc/section2/prc262.htm) and [Helsel and Hirsch's USGS statistical guide, hosted by EPA](https://www.epa.gov/sites/default/files/2015-06/documents/statguide.pdf#page=97).

For an expanded CPU or energy study, use a separate calibration pilot to preregister a fixed sample count before collecting the study data: 30, 40, 50, or 60 paired CPU blocks, and 20, 30, or 40 independent energy pairs per condition. Exclude pilot data from any later confirmatory sample. For CPU, report paired candidate-minus-off differences with a two-sided 95% BCa bootstrap interval using whole blocks and 10,000 replicates. For energy, report paired on/off ratios, their geometric mean, and a two-sided 95% Student-t interval on log ratios, back-transformed to the ratio scale. Include the sample count, raw observations, assumptions, uncertainty, and interval width. No interval-width target is tied to an unapproved product budget. Do not add observations to a fixed cohort based on interim results; a new cohort or an owner-approved sequential design is required. Use predeclared validity exclusions only, record their reasons before inspecting values, retain invalid raw data, and never remove an observation because it is an outlier.

Tier 0 is the routine deterministic regression control set: run F03, F04, F05, and F06 once each, with the extension off and then enabled from a reset state. Check each arm against that fixture's predeclared expected outcomes; do not require the arms to match. Record PASS, FAIL, INCONCLUSIVE, or NOT_RUN for each fixture. Tier 0 collects no cold/warm latency or energy sample and makes no performance acceptance or statistical claim. Its acquisition estimate is four paired smoke runs at 2.5 minutes each, or about 10 minutes per platform/configuration, excluding setup and analysis.

Do not claim inferential confidence from Tier 0 or Tier 1, or from fewer observations than the selected Tier 2 method requires. A finite-workload report describes only its named cases, devices, builds, states, and observed runs. It does not establish performance for unobserved runs, other websites, or a broader population.
### Expected execution cost

These are acquisition-time estimates per platform/configuration cell, not observed durations. They exclude instrument setup, device preparation, charging, analysis, and the separate 50-site compatibility walk. The estimates assume a cold paired block takes 3.5 minutes (90 seconds per arm plus a 30-second reset), a warm pair takes 2.5 minutes (60 seconds per arm plus a 30-second reset), a 10-minute energy pair takes 25 minutes (10 minutes per arm plus five minutes for reset and stabilization), and a cleanup pair takes five minutes (a 60-second settle and 60-second CPU window per arm, a 30-second reset, and 30 seconds for three enable/disable cycles). These are scheduling assumptions, not performance limits.

| Run set | Cold and warm measurements | Energy measurements | Cleanup and controls | Estimated total |
|---|---:|---:|---:|---:|
| Tier 0 routine controls | — | — | Four F03–F06 smoke pairs at 2.5 min each: 10 min | About 10 min |
| Tier 1, added | Thirty cold pairs: 105 min; thirty warm pairs: 75 min | Three active and three idle energy pairs: 150 min | Three F02 cleanup pairs: 15 min | About 5 h 45 min |
| Tier 1, cumulative | Tier 0 plus Tier 1, assuming no runs can be shared | | | About 5 h 55 min |
| Tier 2, n=59 design | 59 cold and 59 warm pairs: 5 h 54 min | 20 active and 20 idle pairs: 16 h 40 min | 30 cleanup pairs: 2 h 30 min; 10–40 additional idle-CPU pairs: 25–100 min | About 25 h 29 min–26 h 44 min |
| Tier 2, n=100 design | 100 cold and 100 warm pairs: 10 h | 20–40 active and 20–40 idle pairs: 16 h 40 min–33 h 20 min | 30–60 cleanup pairs: 2 h 30 min–5 h; 10–20 additional idle-CPU pairs: 25–50 min | About 29 h 35 min–49 h 10 min |

The Tier 2 totals are bounded study estimates, not required work for finite characterization. Where a paired workload can validly supply CPU or memory observations for another measure, preserve the shared trace and avoid double-counting acquisition time. If measurements cannot share a block, add 2.5 minutes per CPU-only idle pair, five minutes per cleanup pair, or 2.5–3.5 minutes per other paired block. A full rerun costs the same as its run set; an invalid pair costs the duration of that pair type. A corrected build starts a new run and does not replace a recorded failure.

The 10 h 10 min calibration estimate covers up to ten matched blocks for each of five named workload-condition pairs per platform/configuration: cold response, warm response, active energy, idle energy, and cleanup. It assumes one selected primary instrument for each pair. A platform-specific alternative replaces that primary; it is not an additional measurement by default. Each separately calibrated instrument-condition pair adds up to 35 minutes for cold response, 25 minutes for warm response, 4 h 10 min for an active or idle energy window, or 50 minutes for cleanup, using the run-time assumptions above. Compatible CPU and memory observations may share a block. A separately required CPU or memory channel adds its own calibration work and is outside the 10 h 10 min estimate. These are planning estimates, not instrument-adequacy results. Multiply cell estimates by the configurations selected through Issue #9.

### Decision rules and severity

Keep correctness outcomes separate from performance characterization.

| Area | Characterization disposition | Final qualification disposition |
|---|---|---|
| Mandatory correctness, accessibility, authorization, privacy, media preservation, restoration, lifecycle, customization, and inheritance | Evaluate against accepted requirements and deterministic controls. Record PASS, FAIL, or INCONCLUSIVE with candidate-bound evidence. | A mandatory failure remains FAIL. Do not waive a hang, broken interaction, known cleanup defect, or P0/P1 issue because numerical performance budgets are pending. Correct material in-scope P2 findings. |
| CPU, memory, energy, input response, first content, correct appearance, and flash duration | Record absolute extension-off and candidate values, paired differences, raw observations, sample counts, variability, attribution, instrument limits, and uncertainty. Use OBSERVED, NOT_RUN, INCONCLUSIVE, or UNATTRIBUTED as applicable. Do not assign performance PASS or FAIL and do not compare against rejected historical values. | Activate performance PASS/FAIL/INCONCLUSIVE rules only after the owner approves and freezes evidence-backed budgets, methods, and platform scope. Use a new preregistered data set. |
| Renderer restoration and detached state | Compare captured site-owned state and record detached-root reachability after the fixed cleanup sequence. Record allocation and process-footprint values as measurements. | Exact restoration and zero reachable detached roots remain correctness requirements. Allocation limits remain pending until the owner approves a performance budget. |
| Instrument adequacy | Report overhead, resolution, repeatability, attribution, and uncertainty for each measure. Relative energy-impact scores remain diagnostic unless validated against the intended energy measure. | Reassess instrument adequacy against the approved metric and budget. If a required quantity cannot be resolved or attributed, report INCONCLUSIVE or NOT_RUN; do not call it a pass. |

Finite-workload acceptance is the approved default for routine qualification after budgets are approved. It applies only to the frozen ten cases, selected platform/builds, states, and observation methods. It requires no statistical corpus weights and makes no claim about unobserved pages or a wider population. Use an expanded statistical study only for an owner-justified question. A mandatory correctness gate remains independent of performance results, and an aggregate score cannot cancel a failed gate.

### Calibration evidence and limits

No integrated Safari instrumentation calibration or repeatability study has run. The [Issue #4 direct-UMD evidence](../evidence/rendering-feasibility/final-feasibility-summary.md) remains historical: active CPU changed from 0.56 to 1.75 CPU-seconds (+1.19), idle CPU from 0.02 to 1.25 CPU-seconds (+1.23), and WebContent RSS from 137.8 to 154.9 MiB (+17.1 MiB). The old jsdom renderer retained 40 detached roots. These observations concern earlier direct-UMD candidates. They do not calibrate the current renderer or integrated Safari extension and do not set a performance target. The corrected renderer's Safari memory behavior remains NOT_RUN.

For each selected instrument-condition pair, use up to ten matched calibration blocks to characterize capture overhead, documented and observed resolution, repeatability, attribution, and uncertainty. The 10 h 10 min estimate covers only the five pairs named above; additional channels and separately calibrated alternatives add work at the corresponding rates. Compare instrument-on and instrument-off observations on the same controlled workload. Preserve raw traces and describe known environmental effects. There is no budget-relative precision cutoff or instrument pass/fail threshold at this stage. If the instrument cannot resolve or attribute a quantity, report that limit and assess an alternative; do not infer a performance pass. Reassess adequacy after the owner approves budgets.

Apple's tool documentation supports the capabilities listed above but supplies no calibration data for this candidate. Relative Energy Impact or Power Profiler subsystem scores remain diagnostic proxies unless their relationship to the intended energy quantity is validated.

The [corpus proposal](rendering-qualification-corpus.md) defines the deterministic fixture families. Synthetic fixtures establish controlled behavior; integrated Safari behavior requires candidate-bound Safari execution. Mark every unavailable platform, site, comparator, permission path, or instrument NOT_RUN and keep that status in the evidence record.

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
| A–B: reconcile requirements and define corpus v1 | Published as commit c6d484e201790906b5578eefb135060c94e5675f; the owner decisions are recorded above. |
| C: define measurement methods and bounded exploratory calibration | Tiered methods, instruments, and execution-cost estimates are documented. Calibration and qualification remain NOT_RUN. |
| D: define budgets and independent gates | Predetermined numerical budgets were rejected. Finite-workload versus population-percentile guarantees and severity/gate semantics are documented; no performance budget is approved. |
| E: finish accessibility, security, lifecycle, and validation traceability | The C–E review candidate is in the [checkpoint E map](rendering-qualification-traceability.md). Historical T3-C/T3-D and Issue #4 dispositions remain unchanged. |
| F: owner approval and protocol freeze | Not started. The protocol remains unfrozen pending review and alignment with the live issue contract. |
| G: validation and PR preparation | Not started; no PR was opened. |
