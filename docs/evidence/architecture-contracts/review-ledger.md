# Issue #5 independent review ledger

## 1. Published review summary before the final receiver correction

The following record was copied from the published description of draft PR #20 when its head was `4376ed1c6cc077afac236b068bb9e96c75d3990c` and its tree was `a4d698d62c1c960bc40f9cb40974d4c5c563824a`. The PR body is the available original record; it reports two independent, read-only reviews and no actionable code issue. No raw review transcript was attached to that description. The GitHub PR snapshot contained no submitted review records or review comments.

1. Cumulative range: `7e361f6a80fadf0e5e2167595eb6848818a45ac6..4376ed1c6cc077afac236b068bb9e96c75d3990c`.
2. Correction range: `7f4da4e8a3cc5bfe67ee3ca8ab15823c960387d6..4376ed1c6cc077afac236b068bb9e96c75d3990c`.
3. Dispositions recorded in the PR body: Control A and D use valid CSS link colors `#6f42c1` and `#3d8f68`; authority regressions have named cases; invalid and whitespace-only committed theme identifiers fail closed at resolver and delivery boundaries.
4. The spec review recorded these nine earlier findings as source-level resolved: native access revision; mutation/receipt privacy; website save targets; permission regrant/discard; schema evolution; artifact identity; binary path keys; Unicode blank Off; popup navigation race.
5. Control D's worker recreation procedure and expected `R0+3`/`R0+4` observations were documented. Its live observation remained `NOT_RUN`.

## 2. Final correction review

The two independent reviews below read candidate `7b045ff362ce38602212fcf572528590a8f0657c`, tree `6eb4ef494050bec0200edc8f18ac48b7af1e4db5`, under release `2026.11.27` and source/policy/builder revision `a536fa90a473c346ac5df8b12125a6d2e877ee78`. They reviewed both `7e361f6a80fadf0e5e2167595eb6848818a45ac6..7b045ff362ce38602212fcf572528590a8f0657c` and `4376ed1c6cc077afac236b068bb9e96c75d3990c..7b045ff362ce38602212fcf572528590a8f0657c`.

1. **Standards review — Bulbasaur.** No actionable source, repository-convention or maintainability finding. The reviewer reported P2 that this section was a placeholder at candidate `7b045ff`; this correction completes the record. The reviewer read source and assertions but did not run tests.
2. **Specification and evidence review — Squirtle.** No actionable source P0/P1 finding. The reviewer independently reported P2 that this section lacked the final review record at candidate `7b045ff`; this correction completes it. The reviewer confirmed the wrapper fingerprints, Team ID/App Group mismatch, all four `NOT_RUN` states, naming supplement and platform limits. The reviewer did not run tests.
3. **Cubic triage.** An earlier local run reported P2 at `receiver.ts:135`: “Malformed fresh document context leaves existing effects active.” A later local run returned zero issues. The P2 is not actionable under the receiver-isolation contract: malformed `topDocument` or navigation cannot establish a current delivery identity, so disconnecting could let stale input release current effects. The regressions at `authority.test.mjs:558-566` preserve the existing effect for those identity failures. Once current identity is established, malformed ancillary context still closes the receiver and releases its effect at `authority.test.mjs:532-535` and `:575-580`.
4. **Review scope.** Both reviews included the task-independent naming notes in `docs/evidence/rendering-feasibility/restoration-followup.md` and `final-feasibility-summary.md`, the generated wrapper source fingerprints, and a read-only inventory of 119 tracked files, no untracked files, and 26,616 ignored paths represented by 16 top-level status entries. Ignored contents were not inspected. The wrapper attempt remains quarantined; neither reviewer treated the signing or Safari controls as qualified.
5. **Supplementary line audit.** An additional read-only review of candidate `7b045ff362ce38602212fcf572528590a8f0657c` found no source issue and corrected a test reference: line 573 verifies initial rendering, while the malformed `systemDark` case is at lines 575-580. The findings document now links to the current receiver checks at lines 131 and 316.
