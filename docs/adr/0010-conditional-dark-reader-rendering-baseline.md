---
status: accepted
date: 2026-12-02
---

# Dark Reader is the conditional initial rendering baseline

## Decision

The owner selected the corrected Dark Reader adaptation as a conditional reference for the first dynamic rendering implementation. [Issue #4](https://github.com/danielbyon/safari-dark-mode-extension/issues/4) preserves the research evidence and transfers unfinished investigation criteria to their receiving issues. The frozen probe stays in the [research archive](https://github.com/danielbyon/safari-dark-mode-extension/tree/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer). Production integration and qualification are still open.

Dark Reader supplies the general page transformation in the study. The product owns preference resolution, activation, eligibility, permissions, frame isolation and cleanup. Apply a bundled compatibility fix only after resolving full eligibility, including an eligible explicit preview. Keep the renderer replaceable. [Activation and preview precedence](0002-scoped-preference-inheritance.md) · [Bundled fixes](0009-bundled-compatibility-configuration.md)

Dark Reader and Noir comparisons are optional when they answer a specific engineering or product question. [Issue #8](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) defines product-owned gates and obtains owner approval of the thresholds before [#9](https://github.com/danielbyon/safari-dark-mode-extension/issues/9) selects platform floors. [Issue #12](https://github.com/danielbyon/safari-dark-mode-extension/issues/12) applies the gates to the integrated implementation on those platforms.

## Context

The fixtures showed useful dynamic transformations and exposed failures in controlled contrast, missing appearance controls, stale stylesheet updates and a standalone native-dark detector that re-enabled a disabled website stylesheet. Frame and resource authorization on trusted HTTPS origins remained `NOT_RUN`. The [final feasibility summary](../evidence/rendering-feasibility/final-feasibility-summary.md) records the tested package for each finding and its severity.

Pure static recoloring does not cover the observed changes to inserted content, CSS variables, inline styles, SVG, and shadow trees. Applying a page-wide filter conflicts with the observed requirement to preserve photographs, screenshots, artwork, video, and canvas content. Building a new dynamic engine would take on a larger compatibility and maintenance burden before the product's first-party contracts exist. The adapted upstream engine is the most supported starting point in the existing evidence, with unresolved requirements retained for follow-up.

## Dependency and artifact identity

| Item | Identity |
| --- | --- |
| Upstream project | [darkreader/darkreader](https://github.com/darkreader/darkreader) |
| Upstream version | 4.9.135 |
| Upstream tag commit | dbf2a1029131280d9dab21ed29f1dfdeb51a6cc7 |
| Published npm package gitHead | 16315ce11428af9350d8924cea09c4066725709d |
| Published npm package integrity | sha512-h/gmS/KzY8HgmsgOSFh7ssJnsC5ymuhIwZqxksPKCS1K400OUJyjDPZN1L2YIrzX+oezhVUNnCDZPfmPUvdJNA== |
| License | MIT; retain the upstream copyright and license notice |
| Corrected renderer SHA-256 | 837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13 |
| Corrected localhost package SHA-256 | 9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58 |
| Corrected public-site package SHA-256 | a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282 |
| Cumulative upstream TypeScript adaptation | Stage C (+412/−223) plus the proxy correction (+133/−52) gives 545 additions and 275 deletions, or 820 changed lines across nine files. A direct Git/Myers diff of those files from the npm gitHead to the corrected source gives 539 additions and 269 deletions. |

The tag commit and npm package gitHead are separate provenance points. The exact npm integrity pins the published tarball. Source replay started from that package gitHead, rebuilt pristine Dark Reader and each retained adaptation stage, and matched the recorded UMD hashes byte for byte through the corrected renderer. The replay is documented in the [restoration qualification](../evidence/rendering-feasibility/proxy-restoration-qualification.md).

The archive tag `archive/issue-4-rendering-feasibility-2026-12-02` resolves to `d009dae53628ba4ac9f013f9f1d56177e0d49929`. The archive preserves the audited upstream UMD, its MIT notice, the adaptation patches and the build procedure. The three SHA-256 values above identify the corrected renderer and two locally generated packages. Only the localhost package completed the recorded bounded Safari controls. All three public-site runs were `NOT_RUN`. [Audited upstream UMD](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/darkreader.js) · [MIT notice](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/DARK_READER_LICENSE.txt) · [Adaptation patches](https://github.com/danielbyon/safari-dark-mode-extension/tree/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/patches) · [Corrected localhost and public build commands](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/proxy-restoration-qualification.md#1-artifact-identities)

## Consequences
The first product adapter passes `ignoreInlineStyle: ["*"]` to the pinned renderer on each enable. That skips per-element inline overrides, so inline-driven text, backgrounds, borders, SVG styles, and dynamic widgets may remain light or mixed. Generated stylesheet rules and root-level custom-property processing can still change computed appearance. This is the bounded coverage decision owned by #15; it does not establish renderer parity, change #16 stylesheet freshness and strict-CSP limits, or complete #12 Safari qualification.


Each upstream update requires patch replay, conflict review, regression coverage and independent review of the affected behavior. Further adaptation needs a reproducible product failure. [Issue #5](https://github.com/danielbyon/safari-dark-mode-extension/issues/5) remains blocked until #4 completes. It owns the runtime contract, including popup delivery and document isolation. The recorded popup failure still has no established cause.

1. [Appearance and accessibility (#15)](https://github.com/danielbyon/safari-dark-mode-extension/issues/15) owns the P1 controlled contrast failures and missing independent link color, saturation, warmth and default-off content-image dimming. Dimming includes reliably classified CSS content backgrounds and excludes interface icons and video.
2. [Native dark mode and stylesheet refresh (#16)](https://github.com/danielbyon/safari-dark-mode-extension/issues/16) owns per-frame native-dark reevaluation, preservation of disabled website sheets, and ordinary CSSOM and adopted stylesheet refresh. The standalone detector finding is Major if adopted.
3. [Website state during cleanup (#17)](https://github.com/danielbyon/safari-dark-mode-extension/issues/17) owns the P2 inline ownership collision confirmed by source review. Runtime reproduction is `NOT_RUN`. The archived test changes the priority. The missing regression must enable rendering, have the website write the renderer's exact inline value **and priority**, then disable rendering and verify that the website's write survives. In the jsdom forced-collection control, pristine Dark Reader and Stage C each retained all 40 detached shadow trees after Disable. The corrected renderer did not run that control. This Major synthetic finding transfers to #17 for cleanup and #12 for Safari resource qualification. Safari impact remains `NOT_RUN`. [Restoration patch](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/patches/rendering-restoration.source.patch) · [Reachability counts](../evidence/rendering-feasibility/comparison-data/comparative-shadow-reachability.json) · [Existing priority-change test](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/tests/renderer-restoration.test.mjs#L194-L205)
4. [Frame and resource authorization (#18)](https://github.com/danielbyon/safari-dark-mode-extension/issues/18) owns independent frame and resource grants, including nested imports, redirects and revocation during a pending read. Unknown, stale, denied or revoked authorization blocks rendering or reading. An explicit preview still requires Safari authorization, valid purchase access and Pause Everywhere off.

Issue #12 verifies the applicable implementations, restoration and resource behavior, popup delivery, Safari first paint and performance. The original comparative checks retain their recorded outcomes, including the unfinished competitor runs.

## Reconsideration

Reopen engine selection if the frozen adaptation cannot meet an accepted mandatory product gate, if a required fix would materially expand engine or security-boundary changes, if maintenance becomes unsustainable, or if a concrete alternative demonstrably meets the product gates with lower total cost. A competitor advantage alone does not trigger replacement.

## Related records

- [Issue #4 final feasibility summary](../evidence/rendering-feasibility/final-feasibility-summary.md)
- [Issue amendment proposals as written before publication](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/issue-amendment-proposals.md)
- [Bundled compatibility configuration](0009-bundled-compatibility-configuration.md)
- [First-release appearance controls](0007-first-release-appearance-controls.md)
