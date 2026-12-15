# Local qualification record

This record separates local source checks, generated Safari host builds, and runtime evidence. It applies to the replacement candidate recorded after the final local checks.

## Local checks

| Check | Result | Evidence |
| --- | --- | --- |
| Locked dependency install | PASS | Node 26.15.0 and npm 11.21.3; `npm ci` installed 188 packages. The output included an `fsevents` install-script warning. |
| TypeScript and Svelte diagnostics | PASS | `npm run typecheck`; Svelte reported 0 errors and 0 warnings. |
| Lint | PASS | `npm run lint` with Biome 2.6.9 exited 0. It reports five informational style suggestions in the pre-existing `scripts/write-host-manifest.mjs`. |
| React suite | PASS | Eight shared cases passed. |
| Preact suite | PASS | Eight shared cases passed. |
| Svelte suite | PASS | Eight shared cases passed. |
| HTML reference suite | PASS | Eight shared cases passed. |
| Four-target build | PASS | React, Preact, Svelte, and HTML reference outputs built. |
| Combined local check | PASS on retry | `npm run check` ran diagnostics, lint, all four suites, and all four builds. One earlier invocation hit `Abort trap: 6` while starting React tests; the isolated React suite and full retry passed. |
| Safari host package and build | PASS | `npm run build:safari-hosts` generated a versioned host run, built all four apps with `Sign to Run Locally`, no team, and no provisioning profile, then verified app and extension signatures. The packager warned that manifests lack icons. No app was launched. |
| Startup summary parser | PASS | A temporary synthetic 20-row input verified order checks and per-candidate median/range output. It is not Safari measurement evidence and was deleted after the smoke run. |
| Cubic local review | PASS | `cubic review --json` returned an empty issue list. Cubic repository context was unavailable because the account has no access to this repository's Cubic settings or review learnings. |

Each popup build contains its own page, JavaScript, CSS, and manifest. Manifests request no extension permissions. The [decision record](../docs/decision.md) lists byte counts for the local build output.

## Independent review and CI

Independent non-authoring Standards and Spec review: NOT RUN. This session has no authorized independent reviewer. The Orchestrator's earlier inspection and Cubic review do not satisfy that requirement. No hosted Codex or Cubic review was requested.

The task-owned [pull-request workflow](../../../.github/workflows/popup-framework-evaluation.yml) is present but has not run. PR-triggered required CI applies to the exact published draft candidate and remains NOT RUN because publication is outside this handoff.

## Safari and platform evidence

Actual Safari toolbar-popup qualification, startup measurements, offline/CSP runtime behavior, and iOS 17, iPadOS 17, and macOS 14 runtime qualification are NOT RUN. The UI access failure and exact evidence limits are recorded in [host observations](host-observation.md). Static target and dependency evidence is recorded separately in [the platform-floor inventory](dependency-floor.md).

## Candidate identity

Commit and tree identities are supplied in the native-chat handoff for this record. They bind the checks above to the exact candidate.
