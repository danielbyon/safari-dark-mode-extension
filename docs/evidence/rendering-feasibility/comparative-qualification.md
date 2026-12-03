# Issue #4 comparative qualification checkpoint

## 1. Identity and Safari status

The worktree opened at HEAD `55a66648b0777bf2459c7f9c3b65bae1478410ab` on `codex/issue-4-rendering-feasibility` with the expected two tracked modifications and 73 untracked paths. The pinned policy is `a536fa90a473c346ac5df8b12125a6d2e877ee78`, release `2026.11.27`. Stage C package SHA-256 `a1a6cc933fca1eed969190be6eac4589f9ee0bdb2ab582eaa169c3bccfa76b36` and renderer SHA-256 `8aa65305c4622f401acb60d3d42228f6659eb66e570e5997ead233d58a930906` both matched. The localhost fixture responded HTTP 200.

The installed apps report Dark Reader for Safari 2.2.0 (38) and Noir 2026.2.4 (369). On December 2, Safari manually passed the corrected candidate's permissive- and strict-CSP localhost controls in the Isolation Lab. The Playwright WebKit instrument also completed its extension-off and corrected UMD candidate runs. A matched four-renderer Safari comparison, active Dark Reader and Noir rendering, public-site comparisons, visible timing and Safari CPU/RSS remain `NOT_RUN`. The commercial Dark Reader sentinels returned when that extension was turned off, while Noir remained on. The commercial-only reproduction has not been run. The prior light Safari observation and Stage A–C controls remain attributed to their original candidates. The frozen Stage C manifest excludes the three public hosts. [Prior comparison](comparison-qualification.md) · [Corrected localhost controls](proxy-restoration-qualification.md) Section 9 records the later Noir-only localhost observation.

## 2. Detached shadow trees

The same script ran in three separate Node 26.14.0/jsdom processes. It detached 40 synthetic hosts, each with a shadow root, a stylesheet and an inline-styled child. It sampled weak references after 12 forced collections during rendering and 12 after disable. In each active renderer run all 40 hosts had renderer styles before removal.

| Condition | Hosts / roots / children after detachment | After disable |
| --- | --- | --- |
| Renderer off | 0 / 0 / 0 | 0 / 0 / 0 |
| Pristine Dark Reader 4.9.135 | 40 / 40 / 40 | 40 / 40 / 40 |
| Stage C | 40 / 40 / 40 | 40 / 40 / 40 |

The retention reproduces in pristine Dark Reader and therefore predates Stage C. The runs reached the same ceiling, so the counts cannot establish equality of retained bytes or eventual collection time. Safari memory impact remains unmeasured. [Raw counts](comparison-data/comparative-shadow-reachability.json) · [Archived shared script](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/comparison-data/shadow-reachability.mjs) · [Website-state cleanup (#17)](https://github.com/danielbyon/safari-dark-mode-extension/issues/17) · [Integrated resource qualification (#12)](https://github.com/danielbyon/safari-dark-mode-extension/issues/12)

## 3. Static and filter controls

The exploratory run used Playwright WebKit 2388 on the versioned localhost article fixture. Two temporary stylesheets tested fixed semantic colors with the authored chart surface and root inversion with compensating rules for known media and charts. The script also ran off and the exact Stage C renderer. The fixed rules target fixture selectors. The test does not implement classification or a replacement engine.

| Observation | Off | Stage C | Static stylesheet | Root filter with compensation |
| --- | --- | --- | --- | --- |
| Input border / focus outline against article | 5.22 / 6.74:1 | 2.82 / 2.76:1 | 8.10 / 11.11:1 | `NOT_RUN` for post-filter contrast |
| Canvas series against its surface | 7.01 / 6.28:1 | 2.49 / 2.78:1 | 7.01 / 6.28:1 | Chart crops changed, including white `(255,255,255)` to `(253,253,253)` |
| SVG and canvas crop compared with off | Reference | Both changed | Both identical | Both changed |
| Updated ordinary CSSOM / adopted background | Authored | Stale at 500 ms | Authored | Latest source exposed before the filter |
| Sampled state after disable/removal | Reference | Matched off | Matched off | Matched off |

Static styling preserved the exact chart crops by retaining the original surface and strokes. The root filter processed the chart's composited pixels. Its compensating rule did not reproduce the original pixels. The filter shifted the video center from `(0,190,0)` to `(6,179,6)` and the photo center from `(52,67,52)` to `(51,66,51)`. Static center samples matched the reference for photo, background and video, while their whole-crop hashes differed. The measurements do not establish full media equivalence for static styling. The fixed stylesheet and filter left the new CSSOM and adopted colors available because neither held a generated stylesheet cache. In the fixed stylesheet those two samples remained authored light colors. After explicit refocus, the input and focus matched before and after treatment removal. The evidence records the harness and served fixture hashes and checks the paused frame again before capture. [Archived visual comparison script](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/comparison-data/alternate-rendering-methods.mjs) · [Raw values and crop hashes](comparison-data/alternate-rendering-methods.json) · [Initial observation](comparison-data/alternate-rendering-methods-initial.json)

A short WebKit resource run used six-second windows, with 12 consecutive site actions at 500 ms intervals followed by idle and removal. Each condition used a fresh browser, in the order shown. `ps` sampled RSS and cumulative CPU at 500 ms intervals. The aggregate includes the browser, launcher and matched WebKit services. PIDs stayed stable. The run cannot isolate compositor overhead or represent shipping Safari performance.

CPU uses the previous window endpoint as its starting sample, so it includes the phase transition. The raw `second` field is the sample index. Within the idle window alone, the first-to-last values span about 5.5 seconds and total 0.01, 0.22, 0.00 and 0.01 CPU s for off, Stage C, static and filter. The reviewed cost harness SHA-256 is `88c6783c9dc923aeaba09d5b305161d29f7d340d01466558277d25a9eb362db4`.

| Condition | Aggregate CPU active / idle / after removal | WebContent RSS active peak / final |
| --- | --- | --- |
| Off | 0.23 / 0.01 / 0.01 CPU s | 134.4 / 134.2 MiB |
| Stage C | 0.45 / 0.26 / 0.03 CPU s | 152.0 / 152.6 MiB |
| Static | 0.26 / 0.00 / 0.02 CPU s | 134.6 / 134.4 MiB |
| Filter | 0.24 / 0.01 / 0.03 CPU s | 134.7 / 134.6 MiB |

The two CSS treatments were close to off in this sample. Each executed only the fixed fixture rules, and Stage C performed dynamic classification and updates. The results support measuring a narrowly scoped static exception on Safari. They provide no cost ranking for general-purpose engines. [Archived cost script](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/comparison-data/alternate-rendering-cost.mjs) · [Raw samples](comparison-data/alternate-rendering-cost.json)

## 4. HTTPS authorization proposal

This proposed control was `NOT_RUN`. It required three owner-controlled HTTPS origins on port 443 with trusted certificates, one each for the document, frame and stylesheet. With its grant off, the frame origin could also serve as the denied redirect destination. The pinned guard excluded a loopback IP, localhost, `.test` and nondefault ports from the positive resource path. The proposal assumed an existing provisioned service, with no new deployment, DNS override, certificate exception, system-wide trust change or guard change. [Pinned guard](https://github.com/darkreader/darkreader/blob/16315ce11428af9350d8924cea09c4066725709d/src/utils/network.ts#L105-L145)

The proposed Lab instrument needed separate approval and exact host access for all three roles. The document grant would stay fixed while the frame grant varied. With document and frame state fixed, only the resource grant would vary for the fetch pair. The site could apply the stylesheet without a CORS read grant, with ordinary CSSOM and fetch failure checked while the extension was off. The loader would check current document and frame scope and the resource grant before reading, refuse unexpected redirects before following them, and discard results on a grant or document change. A page could confer no authority. Candidate-guard decisions, loader decisions and browser transport each had a separate expected result.

A server-held response would allow revocation during a pending read, with zero renderer writes expected after release. In the redirect case the still-authorized document would initiate the load, the first server would return the fixed `Location`, and the denied destination should receive zero requests. The plan called for sanitized counts and hashes, restoration of the original Lab permissions, removal of the disposable instrument and shutdown of the fixture session. No suitable service was supplied. The production implementation remains fail-closed, including independent frame eligibility. [Frame and resource implementation (#18)](https://github.com/danielbyon/safari-dark-mode-extension/issues/18) · [Integrated qualification (#12)](https://github.com/danielbyon/safari-dark-mode-extension/issues/12)

## 5. Engine directions

| Direction | Evidence and remaining burden |
| --- | --- |
| Adapt Dark Reader | Reuse working adaptive and restoration behavior. Mandatory gaps include accessible adaptive output, dynamic CSSOM/adopted sheets, native ownership-aware detection and frame/resource authorization. Independent link color, warmth, saturation and image dimming need adapter or engine work. Each upstream update already carries six TypeScript patch sites, replay and Safari regression cost. |
| Alternative dynamic renderer | Midnight Lizard is an MIT-licensed candidate that advertises independent control of links, saturation and image shading. It documents Chrome and Firefox builds. A Safari port, reusable rendering boundary, permission model, cleanup, accessibility and performance are unqualified. The source survey supplies a candidate for later review. [Upstream repository](https://github.com/Midnight-Lizard/Midnight-Lizard) |
| Hybrid rendering | Fixed rules recovered the input and chart contrast in the controlled fixture. Preserve an authored chart surface and pixels together when a bounded compatibility rule can identify that chart. Arbitrary canvas/media classification and maintenance across sites are still open. Full-page inversion changed sampled media even with exceptions, so the result does not support a general filter fallback. |
| Custom renderer | Gives control over color-role semantics, sheet ownership and teardown. It must supply the dynamic cascade, state roles, media handling, native transitions, frame authorization, preview behavior and reversible cleanup already partly demonstrated by Stage C. No comparative result establishes a benefit that justifies the full implementation burden. |

Controlled contrast, safe authorization and restoration are mandatory. Lower idle cost and broader cooperation with author-defined chart semantics can improve the choice after the comparable runs. The [archived candidate audit](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/plans/rendering-candidate-audit.md) records the requirements and decision boundaries considered at Stage C.

## 6. Independent review

Litwick reviewed the first visual capture. Raichu independently verified the correction to capture order, video checks and focus sampling. The corrected JSON matches the runner and the three preflight response hashes for HTML, JavaScript and CSS. Those hashes do not bind actual browser response bodies, media ranges or the replacement stylesheet. Absol verified the sampled CPU/RSS calculations and the fixed-order instrument limits. All three reviews support only the fixture-level claims. The original reviews were nonportable host files (`/tmp/issue4-alternate-litwick.md`, `/tmp/issue4-comparative-raichu.md` and `/tmp/issue4-comparative-absol.md`). [Archived review account](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/comparative-qualification.md#6-independent-review)

## 7. Corrected renderer follow-up

On December 2, the existing Playwright instrument ran against the corrected UMD from localhost package `9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58`. The UMD hash was `837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13`. The detector bundle hash was `832b9ea4e1c817d1e73773b8ebccf18732b9a8163e2334564e8955474a8e3ba3`. Node was 26.14.0, Playwright 1.65.1 and the browser was bundled WebKit 2388. The run used a 1024 × 768 viewport, scale 1 and light appearance. The verified responses came from the existing fixture servers on ports 4173 and 4174. The raw observations, cost samples and screenshots are in [the corrected run directory](comparison-data/corrected-candidate-2026-12-02/). [Archived rendering method](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/measure-comparison.mjs) · [Archived cost method](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/measure-comparison-cost.mjs)

| Condition | Existing instrument result | Qualification limit |
| --- | --- | --- |
| Extension off | Measured | WebKit 2388, not shipping Safari |
| Corrected Dark Reader UMD | Measured | Direct in-page UMD, not the Safari extension bridge |
| Dark Reader for Safari | `NOT_RUN` in Playwright | Safari-only comparator. One partial Lab sentinel control is recorded above |
| Noir | `NOT_RUN` in Playwright | Safari-only comparator. Sentinels remained present with Noir on in the recorded control |

The corrected UMD changed the article surface to `rgb(24, 26, 27)`, body text to `rgb(232, 230, 227)` and links to `rgb(113, 189, 249)`. Separate background and text values took effect. Brightness, contrast, grayscale and sepia also changed their sampled colors. The `linkColor`, `saturation`, `warmth` and `imageDimming` probes matched the adaptive defaults. These public API options did not provide those independent controls. In the default adaptive run, the photograph, screenshot, artwork, video and canvas bitmap matched their extension-off hashes. The sampled CSS background image crop changed. The `imageDimming` probe did not dim the content images.

The ordinary CSSOM target retained its initial transformed color after the site changed the rule, through the additional 500 ms sample. The adopted sheet also stayed stale until disable. Disable restored both latest authored values, and a held stylesheet completed after disable without an extension write. These remain material dynamic rendering gaps. Earlier Stage C measurements found adaptive input-border/focus contrast of 2.82:1 and 2.76:1 and canvas series contrast of 2.49:1 and 2.78:1. The corrected run reproduced the sampled adaptive colors. It did not rerun the ratio calculations. The previous ratios remain attributed to Stage C. [Stage C measurements](comparison-qualification.md#2-appearance-and-controlled-accessibility)

The detector returned false on a light page with a dark hero and returned false on repeated samples of its own adaptive and custom renderer output. A dark page made by the site's CSS returned true. The separate authored `darkreader` marker control was a false negative. After the detector evaluated that page, it re-enabled the site sheet. `Use My Theme` activation and recovery remained adapter behavior and were not measured by this engine run. The WebKit frame fixture exercised same-origin imports and controlled CORS reads. An unreadable cross-origin sheet still produced a `SecurityError`. These synthetic results do not establish Safari permission or transport enforcement.

| Condition | Aggregate CPU during 30 s active / idle / after disable | Peak aggregate RSS | Peak WebContent RSS | Warm page-ready median and range | Warm two-frame median and range |
| --- | --- | --- | --- | --- | --- |
| Off | 0.56 / 0.02 / 0.03 CPU s | 392.1 MiB | 137.8 MiB | 27.67 ms, 26.17–28.11 | 43.89 ms, 39.26–54.81 |
| Corrected UMD | 1.75 / 1.25 / 0.08 CPU s | 417.1 MiB | 154.9 MiB | 25.32 ms, 24.80–27.25 | 71.59 ms, 68.63–81.77 |

Each condition has 91 process samples over about 90 seconds, roughly one second apart. The off WebContent process peaked at 137.6 MiB during the active window and 137.8 MiB during idle. The table reports full-run peaks. [Process samples](comparison-data/corrected-candidate-2026-12-02/cost.json) Aggregate CPU includes process transitions at each phase boundary. The action-to-page-update sample medians were 42.10 ms off and 46.62 ms with the UMD. This is one WebKit run and does not estimate Safari resource use. The harness does not capture physical display flashes. Safari timing and CPU/RSS are `NOT_RUN`.

At this checkpoint the evidence supported continued Dark Reader adaptation with narrow, static site fixes and deferred production selection. The owner approved a conditional baseline on 2026-12-02. [ADR 0010](../../adr/0010-conditional-dark-reader-rendering-baseline.md) The corrected Safari restoration pass establishes behavior for the tested permissive and strict localhost controls. Remaining mandatory gaps include the measured contrast failures, CSSOM and adopted-sheet freshness, native detection and ownership, scoped permission enforcement, and the separate adapter controls for appearance and content media. The archived Stage C subtotal and the proxy correction add up to 545 additions and 275 deletions in nine TypeScript files. Every upstream update requires replay and regression review. No additional engine modification is authorized by these measurements.

## 8. Comparison checkpoint before the Noir-only run

The owner-reported bounded Safari pass is accepted for corrected localhost package `9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58`. Its embedded renderer is `837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13`. The authorized public package is `a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282` and carries the same renderer. Historical package results remain attributed to their original hashes.

| Condition | Evidence at this checkpoint | Remaining limit |
| --- | --- | --- |
| Extension off | Measured by the existing WebKit 2388 instrument. | No matched Safari comparison run. |
| Corrected candidate | Measured by the WebKit instrument and passed the recorded permissive- and strict-CSP localhost restoration controls in Safari. | Safari performance, first-frame timing and visual-flash duration remain unmeasured. |
| Dark Reader for Safari | A partial sentinel observation exists. Both website-owned sentinels were absent with Dark Reader enabled, then present after Dark Reader was disabled while Noir remained enabled. | The Dark Reader-only condition has not been reproduced independently. Active rendering and restoration are `NOT_RUN`. |
| Noir | Sentinels remained present with Noir on and the candidate and Dark Reader off. | Active rendering and restoration are `NOT_RUN`; the recorded Noir Web Apps warning remains unresolved. |

The existing Playwright instrument measures the extension-off page and the direct corrected UMD. It cannot load the Safari-only Dark Reader and Noir extensions. The matched four-condition Safari comparison therefore remains incomplete. The prior sentinel loss is associated with Dark Reader being toggled, but Noir was still enabled and the test did not observe when the nodes disappeared. The proposed independent control required the candidate and Noir off, Dark Reader alone, then a Dark Reader-off reload. That sequence remains `NOT_RUN`. No further investigation of the popup delivery failure was started. The earlier trace observed zero `get-state` messages in one candidate isolated context, but it does not establish whether the popup sent a command, selected another tab or reached a different isolated context.

The initial workstation check found Safari on Personal — Issue 23. The existing Isolation Lab window was selected and showed its Start Page with the corrected localhost candidate. The owner then reported enabling Dark Reader and Noir in the Lab. During follow-up, Safari returned to Personal — Issue 61 and the Computer Use surface reported further app changes; the Lab state and localhost grants could not be rechecked, and no comparison ran. No extension or permission setting was changed by the agent. Public-site measurements remain `NOT_RUN`; the Computer Use surface refuses public URLs, and no alternate browser route was used. The [archived comparison checklist](public-comparison-instrument.md#6-archived-manual-measurement-checklist) describes the planned owner-operated steps.

At this checkpoint the WebKit run supported continued bounded qualification and left production selection open. The study still called for accessible contrast, current ordinary CSSOM and adopted-sheet rendering, ownership-aware native-dark detection, Safari frame and resource authorization, and a complete Safari comparison. The owner subsequently selected a conditional baseline and ended the competitor comparison. Product qualification remains open. First-party adapters are still needed for independent link and appearance controls, content-image dimming and preference resolution. The Stage C subtotal plus the final proxy correction accounts for 545 additions and 275 deletions across nine upstream TypeScript files. Each upstream update requires patch replay, artifact identity checks and targeted Safari restoration review. The 30-second WebKit CPU/RSS result is not a Safari performance estimate. Safari, Dark Reader and Noir performance remain `NOT_RUN` because the existing instrument cannot observe Safari extension processes and no comparable native measurement was captured. Product gates and integrated Safari measurements carry forward under Issues #8 and #12. [ADR 0010](../../adr/0010-conditional-dark-reader-rendering-baseline.md) · [Product gates (#8)](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) · [Integrated qualification (#12)](https://github.com/danielbyon/safari-dark-mode-extension/issues/12)

## 9. Localhost comparison: 2026-12-02

The four localhost conditions produced the following evidence.

| Condition | Observation |
| --- | --- |
| Extensions off | The strict-CSP fixture stayed light at `#f4f4f4`. The site-authored metadata sentinel and `site-owned-lookalike` element were present. |
| Corrected candidate | The owner-accepted bounded Safari pass remains valid for package SHA-256 `9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58`, using renderer SHA-256 `837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13`. Its enable, disable and repeated-cycle evidence was not repeated. This run did not establish a candidate-specific sentinel result. |
| Dark Reader for Safari | No confirmed result for the requested Dark Reader-only sequence. The earlier partial observation was made while Noir remained enabled and did not establish when the sentinels disappeared. See Section 8; independent reproduction and cause attribution remain `NOT_RUN`. |
| Noir | With the candidate and Dark Reader off, Noir's localhost mode On visibly darkened the fixture; its theme-color readout changed to `#171c1f` and both site-owned sentinels remained. Turning Noir Off restored `#f4f4f4` while preserving both sentinels. |

The matched active-rendering comparison is incomplete. No confirmed Dark Reader rendering run is recorded. Noir's control establishes visible darkening and restoration on this fixture. The prior candidate pass remains accepted, but its evidence was collected in a separate run. The popup delivery failure remains unresolved; no further investigation was started.

The corrected Safari strict-CSP control followed edits to its designated `site-cssom` element. Direct corrected WebKit still showed stale colors for an ordinary rule edit and a `replaceSync()` call on the existing adopted sheet. This later Safari comparison did not exercise additional stylesheet types or mutation APIs. [Bounded Safari observations](proxy-restoration-qualification.md) · [Corrected WebKit observations](comparison-data/corrected-candidate-2026-12-02/observations.json)

### 9.1 Performance evidence

The existing Playwright instrument measured extension-off and direct corrected-UMD rendering in WebKit 2388 with Playwright 1.65.1. It cannot measure Safari extension processes or run the Safari-only Dark Reader and Noir extensions.

| Measure | Extensions off | Corrected UMD loaded directly |
| --- | ---: | ---: |
| CPU, active / idle / after disable | 0.56 / 0.02 / 0.03 s | 1.75 / 1.25 / 0.08 s |
| Aggregate peak RSS | 392.1 MiB | 417.1 MiB |
| WebContent peak RSS | 137.8 MiB | 154.9 MiB |
| Warm two-frame median | 43.89 ms | 71.59 ms |
| Action-to-update median | 42.10 ms | 46.62 ms |

These measurements describe the WebKit instrument and direct UMD path. Safari, Dark Reader and Noir CPU, memory, flash and responsiveness measurements are `NOT_RUN`; the instrument cannot observe those extension processes and no comparable native recordings were captured. Raw evidence is in the [December 2 run directory](comparison-data/corrected-candidate-2026-12-02/).

### 9.2 Remaining comparison status

The three public-site runs remain `NOT_RUN`. The [archived manual checklist](public-comparison-instrument.md#6-archived-manual-measurement-checklist) preserves the planned conditions. The active Dark Reader visual comparison and native extension performance measurements also remain `NOT_RUN`.

The owner restored the Lab settings after the isolation run. Safari Settings shows Dark Reader and Noir at Value 1 and the candidate at Value 2; the selected Lab profile shows all three enabled and Noir Web Apps disabled. Websites settings show the candidate's existing localhost permission set to Allow. No permission grant changed and no new prompt appeared.

When the existing strict-CSP tab was reopened, it displayed theme color `#f4f4f4`, missing site metadata, a missing latest stylesheet update and a missing site-owned marker. The tab had prior test history; no reload or page action was taken after reopening it. This readout remains unattributed and was not used as a new comparison result.


## 10. Owner-approved closeout

The owner ended further competitor and public-site comparison work for Issue #4. The partial observations above remain historical evidence. Independent reproduction of the Dark Reader sentinel disappearance, and attribution of its cause, are NOT_RUN. The three public-site comparisons are NOT_RUN. No additional comparison instrumentation or browser automation was performed after this direction. See the [final feasibility summary](final-feasibility-summary.md) for the current disposition.
