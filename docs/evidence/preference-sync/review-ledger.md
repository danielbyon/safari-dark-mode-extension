# Review ledger

## Review status

Implementation and package validation are complete in the isolated Issue #6 worktree. Final independent standards and specification follow-up reviews confirmed the code findings are fixed and found no other correctness or specification gaps. The owner chose to keep production conflict semantics as an open T4 decision. The feasibility investigation can conclude with that limitation recorded, but production synchronization architecture and schema adoption remain blocked on approval of final conflict semantics. Actual CloudKit behavior remains unverified pending separate owner authorization.

The local Cubic review found a P1 concern that study-specific persistence logic lives in `PreferenceStore.swift`. This remains disputed: `PreferenceStore` owns the private SQLite connection and transaction that must atomically apply preferences with the outbox, while `PreferenceSyncPersistenceAdapter` provides the typed study boundary and does not expose the database handle. Moving the transaction behind a new general storage abstraction would expand the approved architecture. The trade-off is recorded and no production schema or API is committed.

A later Cubic pass found a P2 concern that the existing `PreferenceWriter` handled both preference and sync request protocols. The sync crash fixture now uses the separate, test-only `PreferenceSyncWriter` executable target at `Tests/PreferenceSyncWriter`; `PreferenceWriter` retains only the existing preference protocol. The required local Cubic rerun was attempted, but the CLI reported that the Cubic subscription had expired. That run produced no further review result, so the candidate is not described as having a clean final Cubic pass.

## Resolved review findings

1. Temporary service unavailability now keeps eligible local edits in the account-scoped outbox.
2. Deletion fencing covers every generation of the same account/configuration pair and does not allow temporary-unavailability state to bypass it.
3. A sync batch applies to copies and commits both replicas only after every operation succeeds.
4. Edit and tombstone operation IDs cannot be reused across operation kinds; empty record incarnations are rejected.
5. The persistence helper uses one prepared operation value rather than optional parameters that callers could mix incorrectly.
6. Deleted-theme references resolve through saved replacement choices, then use the scope-specific fallback. Clock-behind timestamp behavior is tested and documented as a limitation of the simulation.
7. The evidence now includes transition expectations and negative controls, candidate comparison, durable test boundaries, and a bounded CloudKit qualification plan that requires separate owner authorization.
8. The crash harness uses a dedicated sync writer so each process accepts one request protocol.

## Owner decisions and service evidence

- ADR 0003 requires last-edit-wins but leaves the ordering implementation open. The owner chose to leave the production semantics unresolved. The client-timestamp candidate is evaluated experimentally; the clock-behind test shows it does not establish strict chronological last-edit-wins. The evidence compares logical and server ordering alternatives and preserves ADR 0003 without weakening its requirement. Production architecture and schema adoption remain blocked until the owner approves final conflict semantics.
- The bounded CloudKit plan is **NOT_RUN**. Zone deletion enforcement, stale writes, account-event timing, and engine-state recovery have no live service evidence. The separate owner authorization boundary remains in force.

## Review requirements and status

- The approved non-authoring standards and specification reviews, including final follow-up, are complete. The standards reviewer confirmed the generation fence, identity validation, and process-interruption tests; the specification reviewer confirmed the evidence records the pending ordering choice and CloudKit `NOT_RUN` status. No further code or scope gaps were reported.
- The required local `cubic review` ran before the writer separation and found the P2 listed above. The post-fix rerun could not complete because the Cubic subscription expired.
- Direct ChatGPT inspection covers the complete candidate, evidence, test output, and report inclusion. The ordering decision and actual CloudKit qualification remain explicit T4 owner outcomes; no production sync policy is selected here.
- No GitHub review request has been made.

## Evidence scope

- Code validation commit: `087ad77f2e50020dceadf1c96469061152973460` on `codex/issue-6-preference-persistence-sync`.
- Deterministic study tests cover reconciliation and deletion state transitions; file-backed tests cover persistence after reopening; child processes terminate before and after commit to test process-death recovery.
- The separate `PreferenceWriter` and `PreferenceSyncWriter` processes distinguish the existing preference protocol from sync-study transactions.
- The full Swift package test suite, Swift formatting and lint, coverage report, and `git diff --check` passed on this candidate.
- No live CloudKit or Apple Account operation was performed. The service qualification plan remains **NOT_RUN** pending separate owner authorization.
- No GitHub review request was made; none is authorized.
