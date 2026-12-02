---
status: accepted
date: 2026-12-02
---

# Dark Reader is the conditional initial rendering baseline

## Decision

Use the corrected Dark Reader adaptation as the initial dynamic rendering implementation. This selects a direction for implementation; it does not establish production readiness or close Issue #4.

Dark Reader supplies the general page transformation engine. First-party code remains responsible for preference resolution, activation, eligibility, permissions, appearance meaning, frame isolation, and lifecycle coordination. Narrow static compatibility fixes may address demonstrated failures while preserving the rule that fixes apply only after the complete rendering eligibility decision. The renderer integration must remain replaceable.

Competitor parity and competitor-relative performance are not acceptance or release gates. Dark Reader and Noir remain useful references when a comparison can answer a concrete product or engineering question. Issue #8 owns measurable product quality thresholds; this decision assigns none.

## Context

The product must render a broad range of websites while keeping content usable, preferences predictable, resource use reasonable, accessibility intact, authorization narrow, and cleanup reversible. The Issue #4 fixtures demonstrate both useful dynamic transformations and concrete gaps in appearance controls, contrast, stylesheet change handling, native-dark detection, frame authorization, and resource qualification.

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
| Cumulative upstream TypeScript adaptation | 545 additions and 275 deletions across nine files |

The tag commit and npm package gitHead are separate provenance points. The exact npm integrity pins the published tarball. Source replay started from that package gitHead, rebuilt pristine Dark Reader and each retained adaptation stage, and matched the recorded UMD hashes byte for byte through the corrected renderer. The replay is documented in the [restoration qualification](../evidence/rendering-feasibility/proxy-restoration-qualification.md).

The bundled probe identifies Dark Reader v4.9.135 and includes its MIT license. The upstream tag and license are available at [v4.9.135](https://github.com/darkreader/darkreader/tree/v4.9.135), [its changelog](https://github.com/darkreader/darkreader/blob/v4.9.135/CHANGELOG.md), and [its license](https://github.com/darkreader/darkreader/blob/v4.9.135/LICENSE). The three package hashes identify historical corrected artifacts; they do not imply that each artifact completed Safari or public-site qualification.

## Consequences

- Keep the upstream renderer dependency unchanged unless a reproducible failure justifies a separately reviewed adaptation.
- Preserve the 545/275-line patch burden as ongoing maintenance: future upstream updates require a conflict review, regression coverage, and renewed independent review of affected behavior.
- Keep market comparisons optional. Qualification must measure the product's own rendering, accessibility, functionality, resource use, permissions, restoration, and native-platform behavior.
- Do not treat the bounded localhost Safari pass as evidence for untested public sites, cross-origin frames, resource authorization, broad CSSOM handling, native-dark transitions, or production performance.

## Reconsideration

Reopen engine selection if the frozen adaptation cannot meet an accepted mandatory product gate, if a required fix would materially expand engine or security-boundary changes, if maintenance becomes unsustainable, or if a concrete alternative demonstrably meets the product gates with lower total cost. A competitor advantage alone does not trigger replacement.

## Related records

- [Issue #4 final feasibility summary](../evidence/rendering-feasibility/final-feasibility-summary.md)
- [Issue #4 proposed issue amendments](../evidence/rendering-feasibility/issue-amendment-proposals.md)
- [Bundled compatibility configuration](0009-bundled-compatibility-configuration.md)
- [First-release appearance controls](0007-first-release-appearance-controls.md)
