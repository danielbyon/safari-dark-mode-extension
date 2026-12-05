# Rendering qualification decision log

| Field | Value |
|---|---|
| Issue | [#8 — Establish competitive rendering qualification and release gates](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) |
| Status | A–B checkpoint published; C–E proposals prepared for owner review; approval and protocol freeze are pending. |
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
| Worktree state | C–E proposal edits are prepared on the existing task branch; protocol freeze has not occurred | OBSERVED during review preparation |
| GitHub account | danielbyon | OBSERVED using the repository CLI |
| Pinned development process | Release 2026.11.27, commit a536fa90a473c346ac5df8b12125a6d2e877ee78 | VERIFIED against the exact commit and docs/PROCESS.md §4 |
| Issue/PR state at admission | #8 OPEN; #6 and #7 OPEN; #5 CLOSED; no open PR was found in the admission check | OBSERVED workflow state only |

The Issue #6 worktree was present on the same baseline commit with a clean status and no overlapping paths. Issue #7 was open without a task worktree at the admission check. The existing #3 and #4 worktrees were left untouched. Issue #8's scope does not change persistence, synchronization, StoreKit, shared architecture contracts, or experiment infrastructure.

CodeGraph was initialized in the #8 worktree and indexed 42 files at bootstrap. TokenSave was initialized and the task branch was added to its branch index. Serena was activated for this worktree. These are local analysis indexes, not repository-source changes.

## 2. MCP enrollment disposition

**Enrollment disposition: never-enrolled. Execution method: manual Codex.**

The exact task root is /Users/daniel/.codex/worktrees/issue-8-release-qualification/safari-dark-mode-extension. The Issue #8 execution record contains one read-only repo_list_roots check and no root-registration, repo_prepare_codex_task, or repo_write_codex_task operation. No Delegation v3 task ID, task record, or lineage was created in this work. The pinned policy explicitly allows a never-enrolled disposition for manual execution without MCP connectivity.

The active-root listing omitted the #8 path and showed only the primary checkout and Issue #4 worktree; this is corroborating evidence, not the basis for the disposition. No trusted server registry path or offline administration method was verified, and none was changed. No root registration or task preparation was attempted. UNKNOWN_REPO is not used as evidence. No server lifecycle operation or MCP configuration change was made.

## 3. A–B decisions and proposals

| Decision or proposal | Disposition | Owner state |
|---|---|---|
| Corpus size | Use a 50-site candidate set, within Issue #8's 30–50 requirement. | Final pages and coverage still require owner approval at F. |
| Locale and region | Propose English (United States), region United States; record America/Los_Angeles when local time can affect the page or schedule. | Proposal only; not approved. |
| Deterministic coverage | Use fixture families F01–F06 alongside public pages for exact controls and states that live sites cannot hold stable. | Protocol draft; fixture execution not performed. |
| Release gate structure | Keep critical behavior, rendering/resources, and customization/usability as independent gates. | Required by #8; final measures and thresholds not approved. |
| Competitor comparison | Do not require Dark Reader/Noir parity. Use a matched comparison only to answer a specific question. | Consistent with ADR 0006 and ADR 0010. |
| Proposed numeric budgets | Retain the starting values in the qualification plan as unmeasured proposals. | C–E methods are drafted for review; values remain unapproved. |
| Protocol freeze | Do not freeze during A–B. | Requires explicit owner approval at F. |

The corpus list is a candidate inventory. No target page was exercised in Safari or scored in this checkpoint. No account-based site qualification, signing, VM, physical-device, or integrated Safari qualification was performed.

## 4. Historical measurements and limits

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

## 5. C–E proposals and evidence for review

| Area | Proposal | Evidence status |
|---|---|---|
| Instruments | Use Safari Web Inspector and Instruments for page and process evidence; Activity Monitor and `powermetrics` for macOS context; and physical-device Web Inspector/Instruments for iPhone and iPad. Apple documents Power Profiler for iPhone/iOS 26+ and iPad/iPadOS 26+; use Energy Log only where the installed Xcode and OS expose it. | Documentation reviewed; no device attach, candidate trace, or calibration was performed. Simulator energy is not accepted as physical-device evidence. |
| Attribution | Separate Safari WebContent, extension/background, and helper processes where the trace permits. Compare matched extension-off/on runs. Label shared WebContent and system-wide power as candidate-associated only when the evidence supports attribution. | No Issue #8 process map or candidate trace exists. If relevant work cannot be attributed, the affected resource gate is INCONCLUSIVE. |
| Routine controls | Tier 0 uses three measured paired repeats on F01/F02 and one smoke pair on each F03–F06 as a regression signal only. Tier 1 adds ten fixed public/fixture cases with cold/warm latency and peak-memory capture, three active and three idle 10-minute energy pairs with settled-memory capture, and three post-disable CPU/cleanup pairs. | Proposed workload; no sample was executed. Tier 1 can support only finite-workload acceptance if the owner selects that contract at F. |
| Expanded sampling | When a decision needs population inference, use an owner-approved weighted corpus distribution and separate cold/warm strata. The proposal compares the 59-sample one-sided 95/95 maximum bound with the n=100 X90–X99 interval. Choose fixed CPU and energy sample sizes from independent calibration before confirmatory sampling; do not stop based on interim interval width. | Statistical methods proposed; no calibration or qualification samples collected. Do not claim confidence from Tier 0, Tier 1, or a short sample. |
| Acceptance choice | Finite-workload acceptance applies only to the approved cases and observed conditions. Population-percentile acceptance estimates only the owner-approved sampling distribution and requires the declared independent sample design. Both retain the current proposed numeric budgets. | Owner must choose the acceptance contract before freeze; neither is approved. |
| Expected cost | Per platform/configuration: Tier 0 about 51 minutes, including three measured repeats on F01/F02 and one smoke pair on each F03–F06; Tier 1 adds about 3 hours 45 minutes and is about 4 hours 36 minutes cumulative. The 59-sample design is estimated at about 25 hours 29 minutes to 26 hours 44 minutes; the 100-block design at about 29 hours 35 minutes to 49 hours 10 minutes. A full rerun costs the same as its tier. | Planning estimates from stated acquisition assumptions only; excludes setup, charging, analysis, and the 50-site compatibility walk. These durations have not been measured. |
| Public anonymous spot checks | Wikipedia S01, MDN S06, and DuckDuckGo S20 visibly rendered site-owned dark modes. Amazon S13 and Bing S19 exposed public search results. W3Schools S39 rendered a public YouTube player in an embedded frame. | Observed in informal anonymous browser spot checks on 2026-12-05; the browser and OS build were not recorded. These are candidate-selection observations, not extension qualification or frame-permission evidence. |
| Access limitations | Google Search S18 returned 429, eBay S15 returned 403, Walmart S27 showed a robot challenge, and Reddit S34 showed a CAPTCHA. | Observed in spot checks. Do not bypass controls. If they persist, preserve the case as NOT_RUN and do not count it as anonymous coverage. |
| Coverage inference | The proposed mix reduces repeated map, government, and scientific-data pages while adding mainstream search, commerce, and everyday browsing categories. | INFERRED from the coverage tags; this does not establish population representativeness, stability, or accessibility. Owner approval and later qualification remain required. |
| Severity and gates | Propose P0 for severe security, privacy, destructive-state, or systemic integrity failure; P1 for a mandatory requirement violation or substantial functionality loss; P2 for a material localized regression; P3 for a low-impact defect. The pinned policy's P0/P1 predicate remains non-waivable and material in-scope P2 findings require correction. A mandatory failed gate remains failed. | Mapping is proposed for owner review. The pinned policy obligations are accepted; no new severity or qualification result was assigned. |
| Calibration | Use up to ten calibration blocks per instrument and condition. Keep calibration outside confirmatory samples; require repeatability interval and instrument overhead below 25% of the relevant budget to rely on a measure. | Historical direct-UMD observations are exploratory only. Current integrated-Safari calibration is NOT_RUN. |
| Accessibility, lifecycle, security, validation | Trace WCAG 2.2 AA scope and the low-contrast exception; preserve T3-C/T3-D evidence conditions, override and Pause lifetimes, schedule/DST boundaries, per-frame eligibility, preview precedence, and media-dimming controls in the traceability map. | Requirements are traced to existing ADRs and transferred issues. T3-C/T3-D remain UNVERIFIED; integrated Safari validation and all downstream implementation checks remain NOT_RUN. |

The full method and its limitations are in the [qualification plan](../../plans/rendering-qualification.md), and detailed lifecycle and validation conditions are in the [traceability map](../../plans/rendering-qualification-traceability.md). No integrated Safari measurement, calibration, implementation, protocol freeze, or qualification was performed for C–E.

## 6. Owner decisions still required

Before checkpoint F can freeze the protocol, the owner must explicitly decide:

| Decision | Current proposal or boundary | Owner action required |
|---|---|---|
| Corpus, weights, and locale | Approximately 50 candidate sites; en-US/United States; America/Los_Angeles where local time matters. Individual sites and weights remain provisional. | Approve or revise manifest and weights at F. |
| Post-freeze replacements | New version only; minor for equivalent one-for-one coverage, major for scope/weight changes; preserve every old result and failure disposition. Never replace a case to obtain a pass. | Approve versioning, mapping, and replacement reason before any replacement run. |
| Routine acceptance contract | Prefer a bounded finite suite for routine execution; it proves only named cases and observed conditions. Formal P95 applies only to a declared sampling population and independent design. | Choose finite-workload or population-percentile release acceptance; specify population and scope. |
| Statistical design | Keep cold and warm separate. If formal P95 is required, choose the 59-sample one-sided 95/95 maximum bound or the n=100 X90–X99 interval with about 95.14% joint coverage per cell. For CPU and energy means, choose fixed sample sizes from the proposed ranges after separate calibration; no optional stopping. | Approve estimators, sample sizes, and any multiplicity correction. |
| Numeric budgets and rendering oracles | Existing CPU, memory, energy, response, first-content, and flash values remain unchanged proposals. Zero false positives/negatives on required F03 controls is also proposed. Unattributable or below-resolution energy evidence is INCONCLUSIVE. | Approve or revise numeric limits and the fixed-control oracles before confirmation; decide whether energy remains mandatory when attribution is unavailable. |
| Severity and gate behavior | Proposed P0–P3 mapping; pinned P0/P1 non-waiver and correction of material in-scope P2 remain binding. Mandatory failed gates remain failed. | Approve mapping; policy obligations cannot be waived. |
| Platform matrix | Do not select OS minimums here. Apply the frozen protocol after #9 selects supported floors. | Approve device/configuration coverage after #9. |
| Repeated local DST hour | Current schedule contract defines overnight start day and inclusive-start/exclusive-end boundaries but does not choose first or second occurrence in a repeated local hour. | Resolve the ambiguous-hour rule before freeze. |
| Competitor comparison | Dark Reader or Noir is optional and question-specific, not a parity gate. | Request only if a named engineering decision needs it. |

No threshold or acceptance contract may be changed after confirmatory results are observed to convert a failed qualification into a pass.

## 7. Checkpoint status

| Checkpoint | Status |
|---|---|
| A–B: requirements reconciliation and representative corpus | Published as commit `c6d484e201790906b5578eefb135060c94e5675f` (tree `55898e62081b2975ed81a8406b6f0a4d17fce99f`) on `codex/issue-8-release-qualification`; owner review pending. |
| C–E: measurement, budgets, severity, accessibility, lifecycle, security, and validation traceability | Draft proposal prepared on the existing task branch for review; no calibration, integrated Safari qualification, or protocol freeze was run. |
| F: owner approval and freeze | Pending; not performed. |
| G: final validation and PR | Not started; no PR was opened. |
