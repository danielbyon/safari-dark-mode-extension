# Issue #4 worktree bootstrap

## Original probe bootstrap

- Repository: `danielbyon/safari-dark-mode-extension`
- Primary checkout: `/Users/daniel/Projects/safari-dark-mode-extension`
- Task worktree: `/Users/daniel/.codex/worktrees/issue-4-rendering-feasibility/safari-dark-mode-extension`
- Branch: `codex/issue-4-rendering-feasibility`
- Baseline: `55a66648b0777bf2459c7f9c3b65bae1478410ab`
- Pinned development policy: `2026.11.27`, revision `a536fa90a473c346ac5df8b12125a6d2e877ee78`
- GitHub issue: [Issue #4](https://github.com/danielbyon/safari-dark-mode-extension/issues/4)
- Admission snapshot: Issue #4 was open and accepted for the approved feasibility scope; no open pull request covered this work.

The task worktree was created from the verified baseline. The primary checkout remained clean at that commit during bootstrap. The retained Issue #3 worktree was left untouched.

During editing, one relative patch briefly created an untracked README in the primary checkout. It was removed immediately, and the primary checkout was verified clean before work continued. All retained changes are in the task worktree.

## Local tooling

CodeGraph, TokenSave, and Serena were initialized in the task worktree as required. CodeGraph found no indexed code symbols at the baseline; the repository contained plans, ADRs, scripts, and evidence. TokenSave was initialized on `codex/issue-4-rendering-feasibility`, and Serena activated the task root.

## GPT Repo MCP disposition

At the original bootstrap, the post-bootstrap approved-root listing contained the primary checkout but not the task worktree. The approved manual Codex execution path was used. That bootstrap recorded the root as `never-enrolled`. No enrollment was attempted during that bootstrap, and no server lifecycle, MCP configuration, or root registry was changed.

## Safari temporary-install provenance

At the original bootstrap the probe had not been installed. Subsequent installation and rendering observations are recorded in [the initial checkpoint](initial-checkpoint.md) and [restoration qualification](proxy-restoration-qualification.md).

## Evidence-only integration bootstrap

Codex created the new worktree from the clean primary `main` at `55a66648b0777bf2459c7f9c3b65bae1478410ab` under policy release `2026.11.27`, revision `a536fa90a473c346ac5df8b12125a6d2e877ee78`. Before editing, the Git root, common repository, exact branch, commit, clean status and canonical path under `/Users/daniel/.codex/worktrees/issue-4-evidence-closeout` were verified. The original probe worktree and draft PR #14 were at `d009dae53628ba4ac9f013f9f1d56177e0d49929`. The annotated archive tag `archive/issue-4-rendering-feasibility-2026-12-02` resolved to that commit on the remote.

| Worktree | Branch | GPT Repo MCP disposition and evidence |
| --- | --- | --- |
| `/Users/daniel/.codex/worktrees/issue-4-rendering-feasibility/safari-dark-mode-extension` | `codex/issue-4-rendering-feasibility` | **`registered-or-potentially-outstanding`**. After the original bootstrap, the owner verified registration. The closeout's read-only active-root listing independently matched ID `issue-4-rendering-feasibility` and this exact root. This supersedes the original disposition for future reconciliation. |
| `/Users/daniel/.codex/worktrees/issue-4-evidence-closeout/safari-dark-mode-extension` | `codex/issue-4-evidence-closeout` | **`never-enrolled`**. Codex used manual execution from creation, made no enrollment attempt and verified that the new canonical path was absent from the active-root inventory after bootstrap. |

CodeGraph, TokenSave and Serena initialized locally in the evidence worktree. These local indexes are separate from GPT Repo MCP enrollment. Both worktrees were retained. The registry, MCP configuration and server lifecycle were untouched.
