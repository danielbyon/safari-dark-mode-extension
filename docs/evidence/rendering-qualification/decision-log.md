# Rendering qualification decision log

| Field | Value |
|---|---|
| Issue | [#8 — Establish competitive rendering qualification and release gates](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) |
| Status | A–B checkpoint published; owner decisions recorded; C–E review candidate prepared. Protocol freeze, calibration, and integrated qualification have not occurred. |
| Updated | 2026-12-05 |

This log records execution identity, evidence disposition, and unresolved owner decisions. It separates observed state from proposals and preserves the outcomes recorded by earlier issues.

## 1. Execution identity and isolation

| Item | Recorded value | Evidence status |
|---|---|---|
| Repository | danielbyon/safari-dark-mode-extension | DOCUMENTED from the primary remote and verified GitHub identity |
| Primary checkout | /Users/daniel/Projects/safari-dark-mode-extension | OBSERVED clean at admission |
| Baseline commit | 4bc338c778220ac56b64b9fe75117d3867e6bf00 | OBSERVED |
| Baseline tree | 5e400db16fa1a9256d6af7b0195ce0a87d8c0b06 | OBSERVED |
| Task branch | codex/issue-8-release-qualification | OBSERVED |
| Task worktree | /Users/daniel/.codex/worktrees/issue-8-release-qualification/safari-dark-mode-extension | OBSERVED |
| Worktree HEAD/tree at C–E start | c6d484e201790906b5578eefb135060c94e5675f / 55898e62081b2975ed81a8406b6f0a4d17fce99f | OBSERVED; preserves the published A–B checkpoint |
| Worktree state | C–E review candidate is prepared on the existing task branch; protocol freeze and integrated qualification have not occurred | OBSERVED before publication |
| GitHub account | danielbyon | OBSERVED using the repository CLI |
| Pinned development process | Release 2026.11.27, commit a536fa90a473c346ac5df8b12125a6d2e877ee78 | Previously verified for A–B; retained unchanged for this continuation |
| Issue/PR state at admission | #8 OPEN; #6 and #7 OPEN; #5 CLOSED; no open PR was found in the admission check | OBSERVED workflow state only |

At the earlier admission check, the Issue #6 worktree was on the same baseline with a clean status and no overlapping paths, and no Issue #7 task worktree was present. Subsequent Issue #7 coordination identifies its shared-document targets as the commercial-access ADR, the native web-extension plan, and the T5 section of the technical-feasibility plan. None overlaps the four Issue #8 documents. No shared #6/#7 document was changed; the proposed T6/T7 wording below remains an unposted draft.

CodeGraph was initialized in the #8 worktree and indexed 42 files at bootstrap. TokenSave was initialized and the task branch was added to its branch index. Serena was activated for this worktree. These are local analysis indexes, not repository-source changes.

## 2. MCP enrollment disposition

**Enrollment disposition: never-enrolled. Execution method: manual Codex.**

The exact task root is /Users/daniel/.codex/worktrees/issue-8-release-qualification/safari-dark-mode-extension. The Issue #8 execution record contains one read-only repo_list_roots check and no root-registration, repo_prepare_codex_task, or repo_write_codex_task operation. No Delegation v3 task ID, task record, or lineage was created in this work. The pinned policy explicitly allows a never-enrolled disposition for manual execution without MCP connectivity.

The active-root listing omitted the #8 path and showed only the primary checkout and Issue #4 worktree; this is corroborating evidence, not the basis for the disposition. No trusted server registry path or offline administration method was verified, and none was changed. No root registration or task preparation was attempted. UNKNOWN_REPO is not used as evidence. No server lifecycle operation or MCP configuration change was made.

## 3. Owner decisions and dispositions

The owner approved the following decisions in the 2026-12-05 continuation. They supersede earlier “pending owner approval” statements in this draft.

| Decision | Owner disposition | Evidence or limit |
|---|---|---|
| Corpus and locale | APPROVED: corpus v1 has 50 sites, en-US/United States, and America/Los_Angeles when local time matters. | Logged-out public workflows. Site availability is checked at run time; no site is qualified by approval alone. |
| Replacement process | APPROVED: use versioned equivalent-coverage replacements. | Keep every original result and failure disposition. Never replace a failure to obtain a pass. |
| Routine protocol | APPROVED: tiered finite-workload qualification is the routine path; expand statistical sampling only for a justified question. | Finite qualification needs no statistical corpus weights and makes no claim about unobserved pages. |
| DST evaluation | APPROVED: evaluate current local weekday, hour, and minute on each occurrence, including both repeated-hour occurrences. | Do not prefer the first or second occurrence. Keep overnight start-day and inclusive-start/exclusive-end boundaries. |
| Severity and gates | APPROVED: P0 severe security/privacy/destructive-state/systemic integrity; P1 mandatory violation/substantial function loss; P2 material localized regression; P3 low impact. Keep independent gates. | P0/P1 remain non-waivable and material in-scope P2 findings require correction under the pinned policy. Mandatory failed gates remain failed. |
| Physical qualification scope | APPROVED: qualify the selected minimum and representative current supported configurations when they are distinct. | Issue #9 recommends platform floors; #12 runs the candidate-bound qualification. No OS floor is selected here. |
| Predetermined numerical performance budgets | REJECTED. | Measure actual performance first, calibrate from observed results, then derive budgets with product-quality rationale. Do not fail initial characterization against speculative values. |
| Protocol status | NOT FROZEN. | Freeze the measurement protocol and correctness gates after review and after the tracker contract is aligned. Numerical budgets remain pending until integrated characterization and explicit owner approval. |

The owner’s rationale is to observe real-world candidate behavior before setting performance limits. Initial characterization is evidence collection, not a performance qualification pass.

## 4. Historical evidence and rejected budget proposals

The following values appeared in an earlier draft and were explicitly rejected on 2026-12-05. They are preserved as history only. None is a current target, instrument-validity rule, or acceptance criterion.

| Earlier proposal | Rejected value and scope |
|---|---|
| Active CPU | At most 1.5 incremental CPU-seconds per 30 controlled actions, or 50 ms per action on average. |
| Idle CPU | At most 0.6 incremental CPU-seconds per 60 seconds, approximately 1% of one core. |
| Post-disable CPU | At most 0.1 incremental CPU-seconds per 60 seconds, approximately 0.17% of one core. |
| Peak process footprint | At most 25 MiB above extension-off. |
| Settled process footprint | At most 20 MiB above extension-off after 10 minutes idle. |
| Live renderer allocations | At most 5 MiB above extension-off within 60 seconds after three enable/disable cycles. Zero reachable detached renderer roots and exact restoration remain correctness requirements. |
| Active energy | At most 5% increase in a selected energy/power measure over a 10-minute paired trace. |
| Idle energy | At most 2% increase over a 10-minute paired trace. |
| Input response | P95 at most 100 ms, with no controlled sample above 200 ms. |
| First content and appearance | P95 first-content delay at most 100 ms and correct appearance within 100 ms in every block. |
| Flash duration | Partial wrong-theme flash no longer than one display frame; the earlier “no full-viewport flash” proposal is not a separately approved timing gate. Continue recording incorrect appearance and flash duration; a wrong final theme or broken content remains a correctness finding. |
| Instrument precision | CPU interval half-width no more than 25% of a proposed budget; energy interval half-width no more than 1.25 percentage points active or 0.5 points idle. These budget-relative instrument cutoffs are also rejected. |

The Issue #4 final feasibility summary reports the following direct-UMD comparison:

| Metric | Extension-off | Direct UMD | Difference |
|---|---:|---:|---:|
| Active CPU | 0.56 s | 1.75 s | +1.19 s |
| Idle CPU | 0.02 s | 1.25 s | +1.23 s |
| Peak WebContent RSS | 137.8 MiB | 154.9 MiB | +17.1 MiB |

These are harness-specific exploratory observations, not measurements of the integrated Safari extension. They do not qualify any proposed budget. The canonical record is [the Issue #4 final feasibility summary](../rendering-feasibility/final-feasibility-summary.md).

Other transferred evidence remains unchanged:

1. Public-site Safari cells and competitor-only runs remain NOT_RUN where the Issue #4 records say so.
2. The controlled HTTPS resource-origin grant comparison remains NOT_RUN where recorded.
3. T3-C containing-app lifetime and T3-D JavaScript-worker/profile absence remain UNVERIFIED and belong to #12.
4. The confirmed Issue #4 P1 contrast and appearance-control gaps remain open under #15. This draft does not waive them.
5. The native-dark, stylesheet-refresh, restoration, detached-tree, popup-delivery, and frame/resource findings keep their recorded severities and NOT_RUN/UNVERIFIED limits under #16–#18 and #12.
6. #15–#18 retain their implementation and integrated-qualification ownership. Historical findings remain in their original evidence files.

## 5. C–E protocol and evidence

| Area | Current design | Status |
|---|---|---|
| Measurement sequence | Freeze the corpus, exact finite workloads, instruments, provenance, validity rules, bounded sampling, escalation, and correctness gates. Characterize the integrated candidate. Present results and uncertainty. Derive budgets from observations and product-quality considerations. Obtain explicit approval and freeze budgets before separate confirmatory runs. | Owner-approved sequence; detailed protocol remains for review. No characterization or confirmation has run. |
| Tier 0 routine controls | Run F03–F06 once each in extension-off and candidate-on arms from reset state; check each against its predeclared expected outcomes. Four paired smoke runs are estimated at about 10 minutes per platform/configuration. No latency, energy, or performance acceptance claim is made. | Proposed controls-only regression tier; not run. Estimate excludes setup and analysis. |
| Tier 1 finite workloads | Ten named cases: S01, S06, S13, S19, S20, S28, S31, S39, F01, and F02. Three paired cold and three paired warm blocks per case. Record absolute off/on values, paired differences, median and range; n=3 is descriptive only. | Proposed exact workload within the approved corpus. No statistical claim. |
| Energy and cleanup windows | Three paired active and three paired idle 10-minute energy windows on S13; three paired F02 cleanup observations after the fixed enable/disable sequence. | Proposed bounded measurements; all remain NOT_RUN. |
| Instruments and attribution | Use Safari Web Inspector and Instruments; Activity Monitor and powermetrics for macOS context; physical-device Web Inspector/Instruments and Power Profiler where supported, with Energy Log where exposed by the selected OS/Xcode. Map Safari UI, WebContent, extension/background, and helper processes without double-counting. | Documentation reviewed; no candidate trace or calibration exists. Relative energy scores remain diagnostic unless validated against the intended energy quantity. |
| Instrument characterization | Use up to ten matched blocks for each selected instrument-condition pair. The 10 h 10 min planning estimate covers one primary instrument for each of five pairs: cold, warm, active energy, idle energy, and cleanup. Platform alternatives substitute for a primary; separately calibrated alternatives and additional channels add work at the stated per-pair rates. | No budget-relative cutoff or instrument pass/fail threshold. Calibration is NOT_RUN. |
| Expanded statistical work | Use only for an owner-justified question. Keep cold/warm strata separate; approve the target population and weights for population inference. Keep fixed sample sizes and uncertainty methods; no optional stopping. | Bounded sampling design remains available. No sample has been collected and no confidence is claimed from Tier 0/1. |
| Correctness and safety | Keep accessibility, authorization, privacy, media preservation, restoration, lifecycle, customization, inheritance, and independent gate requirements active. | Existing failures and P0/P1/P2 obligations remain unchanged. A hang or broken behavior is not deferred by the budget decision. |
| Public access and native-dark checks | Anonymous spot checks on 2026-12-05 showed Wikipedia S01 and MDN S06 changing to their site-owned Dark appearances through public page controls. DuckDuckGo S20 rendered a dark search interface; its result list was not confirmed populated. Amazon product results and Bing results were public. W3Schools S39 displayed its embedded YouTube thumbnail and player controls; playback remained stopped. No screenshot artifact was retained. | Availability/rendering checks only; no Safari or extension result. Reserve mapping is S18→S19/S20, S15→S14, S27→S28, and S34→S33. Target and Hacker News were publicly retrievable on 2026-12-05; Etsy reserve access was not verified. Preserve blocked originals as NOT_RUN; reserves never erase failures. |
| Historical calibration | Issue #4 direct-UMD observations: active CPU +1.19 CPU-seconds, idle CPU +1.23 CPU-seconds, WebContent RSS +17.1 MiB, and 40 detached roots in the old jsdom renderer. | Historical exploratory evidence only; not calibration for the integrated candidate and not a budget source. |
| Lifecycle and validation | Preserve exact T3-C/T3-D evidence conditions, temporary override and Pause Everywhere lifetimes, schedule boundaries and both repeated-hour occurrences, frame eligibility, preview precedence, and media-dimming controls. | T3-C/T3-D remain UNVERIFIED. Integrated Safari, physical energy, and downstream validation remain NOT_RUN. |

## 6. Remaining owner review

| Decision or action | Current state | Next owner action |
|---|---|---|
| Exact Tier 1 case scripts, state preparation, and measurement windows | The routine finite-workload approach is approved; the ten-case scripts and detailed conditions remain a proposal. | Review the detailed method and any needed corrections before protocol freeze. |
| Performance budgets | Predetermined values explicitly rejected. | Review characterization results, derive budgets with product-quality rationale, and approve/freeze them before confirmatory data are collected. |
| Instrument adequacy | No integrated calibration. | Review observed overhead, resolution, repeatability, attribution, and uncertainty; select alternatives where needed. |
| Tier 2 statistical question | Not required for finite qualification. | Request a specific population or uncertainty question before approving weights or expanded sampling. |
| Platform configurations | No OS floor selected. | Issue #9 recommends floors; qualify the selected minimum and representative current configurations if distinct. |
| Issue contracts | Live #8 and #12 still use the earlier threshold-freeze timing. T6/T7 wording belongs in a plan shared with #6/#7. | Review the draft amendments below before any tracker change. Coordinate with #6/#7 before editing shared planning files. |

## 7. Draft issue amendments — not posted

These drafts are for ChatGPT review. No GitHub issue has been edited or commented on.

### Issue #8 acceptance-criteria amendment

Replace the current requirement to approve and freeze numerical thresholds as part of the pre-qualification protocol with:

> Freeze corpus v1, the finite Tier 1 workloads, instruments, observation methods, provenance, validity rules, bounded sampling/escalation, and mandatory correctness gates before production renderer implementation. Characterize integrated candidate performance and report absolute measurements, paired differences, variability, platform differences, attribution limits, uncertainty, and user-visible consequences. Characterization is evidence collection, not a performance pass. Derive performance budgets from those observations and product-quality considerations; obtain explicit owner approval and freeze them before collecting separate confirmatory performance data. Preserve earlier applicable candidate-bound correctness evidence, but do not retroactively treat characterization data as confirmatory.

### T6/T7 dependency-contract amendment

Proposed wording for the T6/T7 rows and contracts in docs/plans/technical-feasibility.md:

> T6 / Issue #8 owns the measurement protocol and correctness gates and is independently completable before production renderer implementation. Its completion does not require numerical performance budgets or an implementation slice. T7 / Issue #9 owns evidence-backed platform-floor recommendations and outstanding qualification gaps and may use the frozen T6 protocol; it does not wait for Issue #12 final qualification. Applicable implementation slices may supply candidate-bound characterization evidence. Issue #12 owns remaining integrated characterization, owner approval and freeze of evidence-backed performance budgets, and final confirmatory qualification on the Issue #9 selected configurations.

This file also carries T4 for #6 and T5 for #7. The proposed T6/T7 changes have not been applied. Coordinate with #6/#7 owners before editing that shared document. Do not edit docs/plans/native-web-extension-contracts.md or any other #6/#7 shared path in this Issue #8 change.

### Issue #12 qualification-obligation amendment

Add to the qualification obligations:

> Run the frozen Issue #8 correctness protocol and finite characterization workloads on the intended integrated candidate, the selected minimum configuration, and representative current supported configurations when distinct. Preserve applicable candidate-bound correctness evidence and all failure/NOT_RUN/UNVERIFIED dispositions. Present absolute measurements, paired deltas, variability, platform differences, user-visible consequences, instrument limits, and attribution uncertainty. Characterization results are not a performance pass. Derive performance budgets from the evidence, obtain explicit owner approval, and freeze the budget and method before collecting a separate confirmatory performance data set. Continue to enforce all mandatory correctness, accessibility, authorization, privacy, media-preservation, restoration, lifecycle, customization, and inheritance requirements throughout.

The live #8 and #12 issue bodies remain unchanged pending review of these amendments.

## 8. Checkpoint status

| Checkpoint | Status |
|---|---|
| A–B: requirements reconciliation and corpus v1 | Published as commit c6d484e201790906b5578eefb135060c94e5675f (tree 55898e62081b2975ed81a8406b6f0a4d17fce99f) on codex/issue-8-release-qualification; owner decisions are recorded above. |
| C–E: measurement, budgets, severity, accessibility, lifecycle, security, and validation traceability | Review candidate prepared on the existing task branch. Calibration and integrated Safari qualification remain NOT_RUN; the protocol is not frozen. |
| F: owner approval and protocol freeze | Not started; tracker alignment and review remain outstanding. |
| G: final validation and PR | Not started; no PR was opened. |
