# Local qualification record

This record accompanies the exact implementation commit identified in the native-chat handoff. JSDOM, static configuration, and Safari-host evidence are reported separately.

## Local checks

| Check | Result | Evidence |
| --- | --- | --- |
| Locked dependency install | PASS | Node 26.15.0, npm 11.21.3; npm ci installed 188 packages. npm reported an unapproved fsevents install script; no install scripts were approved. |
| TypeScript and Svelte diagnostics | PASS | npm run typecheck; svelte-check reported 0 errors and 0 warnings. |
| Lint | PASS | npm run lint; Biome 2.6.9. |
| React tests | PASS | npm run test:react; 5 passed. |
| Preact tests | PASS | npm run test:preact; 5 passed. |
| Svelte tests | PASS | npm run test:svelte; 5 passed. |
| HTML reference tests | PASS | npm run test:reference; 5 passed. |
| Four-target build | PASS | npm run build; generated React, Preact, Svelte, and HTML reference Safari folders. |
| Combined local checks | PASS | npm run check reran type checks, lint, all four test suites, and all four builds. |
| Output inspection | PASS | Each folder has an index page, one JavaScript bundle, one CSS file, and an isolated manifest. None requests extension permissions. See decision.md for byte counts. |

## Independent review and CI

Independent Standards and Spec review: not run by the author. No hosted Codex or Cubic review was requested. Boba's direct read-only review of the exact commit is pending.

Local Cubic review: PASS on the final local candidate; cubic review --json returned an empty issue list. Cubic repository context was unavailable because the account has no access to this repository's Cubic settings or review learnings.

Task-owned pull-request workflow: added, not run. It checks the exact candidate only after a pull request is opened. Publication is outside this turn.

## Safari and minimum-platform evidence

Actual Safari toolbar popup qualification and minimum-platform runtime qualification are not run. See host-observation.md and dependency-floor.md. These are required gates and are not inferred from a successful build or JSDOM tests.

## Candidate identity

Commit: recorded in the native-chat handoff.

Tree status: recorded in the native-chat handoff.
