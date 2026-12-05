# Rendering qualification decision log

| Field | Value |
|---|---|
| Issue | [#8 — Establish competitive rendering qualification and release gates](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) |
| Status | Checkpoints A–B draft prepared; owner approval and protocol freeze are pending. |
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
| Worktree HEAD/tree | 4bc338c778220ac56b64b9fe75117d3867e6bf00 / 5e400db16fa1a9256d6af7b0195ce0a87d8c0b06 | OBSERVED after creation |
| Worktree state | Clean at bootstrap; the four A–B artifacts are the task changes | OBSERVED |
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
| Proposed numeric budgets | Retain the starting values in the qualification plan as unmeasured proposals. | Not approved; methods and uncertainty rules remain for C–D and F. |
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

## 5. Owner decisions still required

Before checkpoint F can freeze the protocol, the owner must explicitly decide:

1. Whether to approve the proposed 50 pages, the US/en-US region, and the pre-freeze replacement rule.
2. Which measures and severity rules are mandatory and how failures, inconclusive results, and unavailable conditions are reported.
3. Whether the proposed CPU, memory, energy, responsiveness, first-content, and flash budgets are acceptable after C–D method review.
4. Which energy and process-memory instruments are sufficiently available and precise; an unavailable or noisy instrument cannot establish a pass.
5. The required platform matrix after #9 selects the OS floors; #8 will define the same gates for each supported platform.
6. Whether any specific engineering question justifies an optional Dark Reader or Noir comparison.

No threshold may be changed after final results are observed to convert a failed qualification into a pass.

## 6. Checkpoint status

| Checkpoint | Status |
|---|---|
| A–B: requirements reconciliation and representative corpus | Draft artifacts prepared; owner review pending. |
| C–E: measurement detail, budgets, and remaining traceability | Not started in this execution slice. |
| F: owner approval and freeze | Pending; not performed. |
| G: validation, independent review, and draft PR | Not started. |
