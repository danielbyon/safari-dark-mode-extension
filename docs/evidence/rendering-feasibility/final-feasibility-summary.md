# Issue #4 final rendering feasibility

Status: authoritative current Issue #4 summary. Conditional renderer selection is recorded; production qualification remains open. Issue #4 remains open for review.

## 1. Decision

Use the corrected Dark Reader adaptation as the initial dynamic rendering baseline. The owner-approved direction prioritizes the product's requirements: high-quality rendering, usable pages, predictable appearance customization, reasonable resource use, accessibility, narrow authorization, reversible lifecycle behavior, and native Safari integration.

Competitor parity and competitor-relative performance are optional supporting evidence. The exploratory comparison is complete for Issue #4. This does not waive any product requirement or make an unperformed check pass. Numerical release thresholds remain with Issue #8.

## 2. Candidate identity and provenance

| Item | Identity |
| --- | --- |
| Repository / branch | danielbyon/safari-dark-mode-extension / codex/issue-4-rendering-feasibility |
| PR base used by the verified Actions run | 55a66648b0777bf2459c7f9c3b65bae1478410ab |
| PR head tested by the verified Actions run | d8091af421ba0761f7de08a006210e2da2db50d2 |
| Policy pin | release 2026.11.27, revision a536fa90a473c346ac5df8b12125a6d2e877ee78 |
| Renderer | Dark Reader v4.9.135, upstream tag commit dbf2a1029131280d9dab21ed29f1dfdeb51a6cc7, MIT |
| Published npm package gitHead | 16315ce11428af9350d8924cea09c4066725709d |
| Published npm package integrity | sha512-h/gmS/KzY8HgmsgOSFh7ssJnsC5ymuhIwZqxksPKCS1K400OUJyjDPZN1L2YIrzX+oezhVUNnCDZPfmPUvdJNA== |
| Corrected renderer SHA-256 | 837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13 |
| Corrected localhost package SHA-256 | 9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58 |
| Corrected public-site package SHA-256 | a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282 |
| Cumulative upstream adaptation | 545 additions and 275 deletions across nine upstream TypeScript files |

The upstream tag commit and npm package gitHead are distinct. Source replay started from the published package gitHead, rebuilt pristine Dark Reader and each retained adaptation stage, and matched the recorded UMD hashes byte for byte through the corrected renderer. The exact integrity and replay details are in the [restoration qualification](proxy-restoration-qualification.md).

The artifact identities are preserved from their candidate-specific records. The localhost package has a bounded manual Safari pass. The public-site package did not complete public-site qualification.

### CI record

GitHub Actions run 46965784123, attempt 1, succeeded on the verify job. It ran npm run check against synthetic merge commit [2f1b5876d8f5a82a386529c43627ffb49273d147](https://github.com/danielbyon/safari-dark-mode-extension/commit/2f1b5876d8f5a82a386529c43627ffb49273d147), whose parents are base 55a66648b0777bf2459c7f9c3b65bae1478410ab and candidate head d8091af421ba0761f7de08a006210e2da2db50d2. The run is [available in GitHub Actions](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/46965784123/attempts/1).

## 3. Evidence matrix

The findings below distinguish synthetic fixture results, bounded Safari observations, confirmed gaps, and unrun conditions. They are not release thresholds.

| Requirement | Result | Evidence and boundary |
| --- | --- | --- |
| Adaptive rendering | PARTIAL PASS | The controlled WebKit fixture changed article background, body text, and link output under adaptive defaults. The bounded localhost Safari candidate rendered dark mode and restored the page after Disable. These observations do not establish broad site compatibility. See [capability fixture results](comparison-qualification.md) and [restoration evidence](proxy-restoration-qualification.md). |
| Independent background and text controls | PASS in fixture | The two documented color poles changed background and text independently. Brightness 78, contrast 82, grayscale 55, and sepia 45 each changed the sampled output. These are synthetic output measurements, not production settings qualification. |
| Independent link color, saturation, warmth, and content-image dimming | GAP | Trials using linkColor, saturation, warmth, and imageDimming left samples at adaptive defaults; the tested public declarations did not expose those fields. Built-in palettes and contrast-recovery controls remain NOT_RUN. A first-party adapter or separately approved engine change would be required. |
| Text and non-text contrast | GAP | In the adaptive sample, the input boundary measured 2.82:1 and the keyboard focus outline 2.76:1. Under the illustrative palette, error text measured 4.45:1, the input boundary 3.41:1, focus outline 2.29:1, and canvas series 2.07:1 and 2.31:1. These observations identify synthetic failures against WCAG 2.2 AA SC 1.4.3 Contrast (Minimum) and SC 1.4.11 Non-text Contrast. A focus outline was present in the fixture, but general Focus Visible behavior under SC 2.4.7 and occlusion under SC 2.4.11 were not qualified. Issue #8 must define product gates. See [WCAG 2.2](https://www.w3.org/TR/WCAG22/), including [1.4.3 Contrast (Minimum)](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html) and [1.4.11 Non-text Contrast](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast). |
| SVG and canvas charts | PARTIAL / GAP | SVG series retained stronger measured contrast than the canvas series. Adaptive canvas series measured 2.49:1 and 2.78:1, below 3:1 in the tested fixture. The bitmap was preserved, so the unchanged canvas appearance does not demonstrate chart adaptation. |
| Photos, screenshots, artwork, and video | PASS for tested samples | Interior pixel hashes matched the extension-off samples. The tested canvas bitmap also matched. Content-image dimming remains unavailable in the tested configuration. |
| Semantic labels and forms | PARTIAL | The fixture included success/error labels, input boundaries, and focus indicators. The contrast failures above remain. The recorded Safari disable control retained the edited input value; toolbar focus movement is not attributed to the renderer. Representative-site form and accessibility qualification remains open. |
| Dynamic DOM, CSS variables, inline styles, SVG, and open shadow styles | PASS in synthetic fixture | Inserted content, a replacement stylesheet link, CSS-variable and inline changes, SVG fill/stroke, and an open-shadow style were transformed in the recorded probe. This does not qualify every mutation path. |
| CSSOM and adopted stylesheets | PARTIAL / NOT_RUN | The bounded strict-CSP helper reported the fixture's designated site-cssom element. It is not a general stylesheet integration. General CSSOM mutation APIs and adoptedStyleSheets remain unqualified. The existing stale-CSSOM finding remains bounded to its reproducible fixture. |
| Strict CSP and renderer proxy | BOUNDED PASS / UNRESOLVED | The corrected candidate rendered and restored on the recorded strict-CSP localhost fixture, and the fixture-specific CSSOM notification route worked. The older blocked-proxy observation remains attributed to its historical candidate. Visual darkening alone does not establish proxy execution or its world; no CSP policy was weakened. |
| Native-dark detection and reevaluation | GAP / NOT_RUN | The detector produced a false negative for a genuinely dark site using a site-owned stylesheet named darkreader. Automatic reevaluation across website-controlled appearance changes and deliberate Use My Theme overrides remains unqualified. The Stage C restoration result did not establish native-dark detection. |
| Restoration and cleanup | BOUNDED PASS with open limitation | The corrected localhost package passed the recorded manual enable/disable and restoration checkpoint, including repeated cycles and website updates. The detached shadow-tree retention limitation remains open and must be included in resource qualification. See [proxy restoration evidence](proxy-restoration-qualification.md) and [restoration follow-up](restoration-followup.md). |
| Popup delivery and document isolation | UNRESOLVED | The historical popup delivery failure remains recorded. A manual popup denial check verified the disabled UI under Pause Everywhere; it did not prove independent rejection of a directly submitted enable message. No further implementation investigation was authorized in this closeout. |
| Frame and resource authorization | NOT_RUN | No suitable trusted HTTPS origins were available for the approved cross-origin positive and negative controls. Candidate-guard rejection, loader enforcement, transport outcomes, nested imports, redirects, and revocation during pending reads remain separate unqualified conditions. The missing HTTPS authorization control must not grant privileged resource access. |
| Safari CPU, memory, responsiveness, flashes, and first paint | NOT_RUN for the extension comparison | A prior WebKit fixture instrument measured the direct UMD path: CPU active/idle/after-disable 0.56/0.02/0.03 s off and 1.75/1.25/0.08 s with the UMD; aggregate peak RSS 392.1/417.1 MiB; WebContent peak RSS 137.6/154.9 MiB; warm two-frame median 43.89/71.59 ms; action-to-update median 42.10/46.62 ms. This is not a Safari extension or commercial-comparator measurement. |
| Commercial and public-site comparisons | PARTIAL / NOT_RUN | A partial local Dark Reader run observed sentinel disappearance once; independent reproduction and cause attribution are NOT_RUN. Noir darkening was observed, and the earlier Safari record noted a Noir Web Apps extension conflict. No unrelated extension settings were changed in this closeout. No complete equivalent comparison was performed. All three public-site runs are NOT_RUN. The owner ended further comparison work; no additional browser or public-site instrumentation was run. |

The controlled sample’s contrast results are evidence of risk, not final release thresholds. WCAG 2.2 AA applies to the product behavior the extension controls. The following matrix separates confirmed failures from unqualified behavior and assigns the next owner. The confirmed P1 product gaps remain open and have not been waived. The standalone detector finding is Major if that detector is adopted; it is not attributed to the corrected integrated candidate. Frame and resource authorization is NOT_RUN, not a confirmed P1, and must be completed before release qualification.

### Failure and qualification disposition

Severity uses P1 for a confirmed failure or gap against a mandatory product requirement, P2 for a confirmed bounded product regression, and Major for a confirmed material behavior in a capability that has not been adopted. Unqualified or Unattributed means the evidence does not establish a candidate failure or cause.

| Severity and status | Observed behavior | Unqualified behavior and product impact | Downstream owner |
| --- | --- | --- | --- |
| P1, confirmed in controlled fixtures | Product-controlled adaptive output missed WCAG 2.2 AA contrast in sampled input boundaries, focus outlines, error text, and canvas chart series. | Broad site impact and final severity coverage are not measured. Low-contrast controls and chart distinctions can be harder to perceive. | Issue #8 sets the product gates; the proposed appearance-controls implementation addresses the output; Issue #12 qualifies the integrated candidate. |
| P1, capability gap | The tested public renderer API did not expose independent link color, saturation, warmth, or default-off content-image dimming. | Production controls and customized combinations remain unimplemented. Users cannot independently set these appearance choices. | Proposed appearance-controls implementation; Issue #8 defines thresholds and Issue #12 qualifies. |
| Major if adopted, confirmed in a standalone detector experiment | The native-dark detector missed a genuinely dark page and re-enabled a disabled, site-owned stylesheet, making the page dark. See the [detector qualification](comparison-qualification.md). | This was not observed in the corrected integrated candidate. Other native-dark transitions, self-exclusion, and deliberate Use My Theme behavior remain unqualified. | Proposed native-dark and stylesheet integration; Issue #12 qualifies only after implementation. |
| Unqualified, proxy block observed | Safari blocked Dark Reader’s inline page-world proxy on the strict-CSP fixture, while initial visual darkening still succeeded. The fixture’s bounded notification helper refreshed its designated stylesheet. | General CSSOM changes, adopted stylesheets, and stylesheet-method coverage remain unqualified; stale colors may remain after some site updates. | Proposed native-dark and stylesheet integration; Issue #12 verifies Safari behavior. |
| Unqualified security gate, NOT_RUN | No trusted HTTPS origin was available for the approved frame and resource controls. | Candidate guards, loader enforcement, browser transport, nested imports, redirects, and revocation during pending reads were not independently assessed. Unauthorized reads or rendering must remain blocked. | Proposed permission-aware frame and resource implementation; Issue #5 defines the contract, Issue #7 supplies entitlement behavior where applicable, Issue #9 sets platform floors, and Issue #12 qualifies. |
| P2, confirmed by source review; runtime reproduction NOT_RUN | If a website writes the exact inline value and priority currently recorded as renderer output, cleanup treats the value as renderer-owned and restores the older value. The control flow is in the [restoration source patch](../../../Probes/WebsiteRenderer/vendor/patches/rendering-restoration.source.patch) and generated [bundle patch](../../../Probes/WebsiteRenderer/vendor/patches/rendering-restoration.bundle.patch). | A site's latest authored color can be lost on Disable. The existing fixture can reproduce this by writing the renderer's current custom-property value at the same priority before disabling. The correction must track whether the website wrote after renderer application; teardown must not infer ownership from value equality alone. | Proposed website-state cleanup implementation; preserve the finding and correct the ownership tracking before relying on teardown for this collision. |
| Major synthetic limitation, Safari impact NOT_RUN | In three Node/jsdom runs, pristine Dark Reader and the corrected candidate retained all 40 detached shadow hosts, roots, and children through disable. | Safari retained bytes and collection time were not measured. Long-lived pages with detached shadow content may retain memory. | Proposed renderer-cleanup implementation; Issue #8 sets resource criteria and Issue #12 measures the integrated candidate. |
| Unresolved, not reproduced to cause | The popup delivery failure remains recorded, with no implementation investigation started. | Reliability and cause are unknown; no claim is made that direct messaging or Safari transport caused it. | Issue #12 records candidate-bound popup behavior; no correction is assigned without a reproduced cause. |
| Unattributed, NOT_RUN independently | The sentinel pair was absent while Dark Reader and Noir were enabled and present after Dark Reader was disabled while Noir remained enabled. | That sequence does not identify which extension removed the sentinels or when. The Dark Reader-only reproduction and cause remain NOT_RUN. | No product defect owner assigned; preserve the comparator observation and its uncertainty. |
| Disclosure status unverified | Clipboard text entered a Safari address/search flow during an earlier navigation attempt. | Whether any clipboard content reached or was processed by a search service is unverified. No contents were captured or reproduced; clipboard navigation stopped. | Owner incident record; no technical cause or disclosure conclusion assigned. |
| Process requirement, confirmed by independent review | The frozen [package name](../../../Probes/WebsiteRenderer/package.json) and [display name](../../../Probes/WebsiteRenderer/manifest.json) still use feasibility-task wording. The README now uses stable renderer terminology. | This does not change runtime behavior, but the package and display names conflict with the pinned task-independent naming rule. Renaming them would change the frozen package identity and hashes. | No package rename in this correction. Owner approval is required before a new package identity and artifact set are created. |

## 4. Safety and incident disposition

The manual popup denial control passed for the visible UI state. It showed Enable disabled with a blocked-eligibility message. It did not establish enforcement against a directly submitted command. The direct-message authorization boundary remains a runtime and integration obligation.

An unintended clipboard-based search occurred during earlier Safari navigation. Whether clipboard contents were disclosed is unverified. This report contains no clipboard contents, the search was not repeated, and clipboard-based navigation is stopped. The historical incident record remains in [the proxy restoration qualification](proxy-restoration-qualification.md#7-clipboard-navigation-incident).

## 5. Direction and maintenance

The evidence favors reusing the dynamic Dark Reader engine with narrowly scoped compatibility fixes. Pure static recoloring did not cover the observed dynamic DOM and style changes. Page-wide filtering conflicts with the tested preservation of photographs, screenshots, artwork, video, and canvas. A new dynamic engine would take on the same broad compatibility problem while also adding substantial first-party maintenance.

The selected adaptation carries 545 added and 275 deleted lines across nine upstream TypeScript files. Each upstream update therefore needs conflict review, focused regressions, and independent review. Keep the renderer replaceable and avoid further adaptation unless a reproducible mandatory product failure justifies it.

## 6. Obligations and destinations

| Obligation | Destination |
| --- | --- |
| Permission-aware frame activation and resource loading | Proposed implementation issue in [issue amendment proposals](issue-amendment-proposals.md), after the Issue #5 architecture contract; Issue #12 qualifies the integrated result |
| Popup delivery and document isolation | Issue #5 architecture contract and actual integrated Safari checks in Issue #12 |
| Product quality thresholds for rendering, WCAG, site functionality, CPU, memory, and responsiveness | Issue #8; competitor parity remains optional |
| Integrated authorization, lifecycle, restoration, first paint, and Safari behavior | Issue #12 |
| Native-dark detection and reevaluation; general CSSOM and adopted stylesheet changes | Proposed renderer-integration issue in [issue amendment proposals](issue-amendment-proposals.md) |
| Independent link, saturation, warmth, and image-dimming controls; accessible chart and contrast behavior | Proposed appearance-controls issue in [issue amendment proposals](issue-amendment-proposals.md) |
| Detached shadow-tree retention correction and resource cleanup | Proposed renderer-lifecycle issue in [issue amendment proposals](issue-amendment-proposals.md) |
| Preference inheritance and persistence | Existing ADRs 0002 and 0003; Issue #6 owns storage and synchronization |
| Entitlement and purchase access | Issue #7; no renderer entitlement implementation is added here |
| Minimum supported OS versions | Issue #9 |

Issue #5 remains dependent on review of the renderer decision. This closeout does not begin Issue #5 implementation. Proposed follow-up issues are drafts only and are not created or linked in GitHub.

## 7. Reconsideration conditions

Reconsider the renderer if it cannot meet an accepted product-owned mandatory gate, if a required correction needs a material engine or security-boundary change, if the cumulative upstream patch cannot be maintained safely, or if a concrete replacement meets the same gates with lower lifecycle cost. Competitor-relative advantage alone is not a reason to switch.
