# Issue #4 Stage C comparison

> The hashes below identify the exploratory Stage C package measured on December 1. The owner later selected a corrected adaptation as a conditional implementation reference. [ADR 0010](../../adr/0010-conditional-dark-reader-rendering-baseline.md) · [Final feasibility summary](final-feasibility-summary.md)

## 1. Candidate and conditions

At the recorded checkpoint, Stage C was the exploratory candidate at worktree HEAD `55a66648b0777bf2459c7f9c3b65bae1478410ab` under [policy `a536fa90`](https://github.com/danielbyon/development-process/blob/a536fa90a473c346ac5df8b12125a6d2e877ee78/docs/PROCESS.md). The nine-file package SHA-256 is `a1a6cc933fca1eed969190be6eac4589f9ee0bdb2ab582eaa169c3bccfa76b36`. Its renderer SHA-256 is `8aa65305c4622f401acb60d3d42228f6659eb66e570e5997ead233d58a930906`. A scratch rebuild matched the installed package byte for byte. The new fixtures, server routes and measurement scripts are outside the extension package.

The December 1, 2026 run used a Mac17,11 with 128 GiB, macOS 27.2.1 build 26B8132 and AC power. `pmset` reported no recorded thermal or performance warning. The automated controls used Playwright 1.65.1 with bundled WebKit 2388, `1024 × 768` CSS pixels, scale 1, English (US) and light system appearance. The harness runs the packaged UMD directly after page load. Safari's installed extension, isolated content world, host grants and startup timing are outside that harness. Earlier Safari evidence stays tied to [Stage A](restoration-followup.md#6-stage-a-safari-restoration-and-denial), [Stage B](cssom-qualification.md#3-safari-qualification) and [Stage C](native-dark-qualification.md#3-safari-controls).

The study served the article at `http://localhost:4174/fixture.html?comparison=1` and the frame fixture at `comparison=frames`. Port 4173 supplied the alternate browser origin. Both ports shared the localhost grant. The comparison routes preserved the existing strict-CSP and preview routes. [Archived fixtures and routes](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#rendering-comparison-fixtures)

| Media | SHA-256 | Provenance |
| --- | --- | --- |
| [Photograph](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/fixtures/comparison-photo.jpg) | `cd67492dc384a2516604b5b0e7432146424025832306b310336e123045900eba` | NASA Goddard Space Flight Center. [Source](https://svs.gsfc.nasa.gov/30614/) · [Media guidelines](https://www.nasa.gov/nasa-brand-center/images-and-media/) |
| [Screenshot](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/fixtures/comparison-screenshot.png) | `3c9b7b661713e4b4a6480258514fd332041bf35b539967d84e47998b5526cb05` | Synthetic fixture card captured before rendering. |
| [Artwork](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/fixtures/comparison-art.svg) | `d4db21ea2af6bd6dbb1517be8d44ab3961246c928553c33ecf4b3b8dbdb427c4` | Original geometric fixture artwork. |
| [Video](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/fixtures/comparison-video.mp4) | `c5a93ef005e1c329b488cd9993c23afb837754d18ad4455993b2946b89f5b5f2` | Generated SMPTE color bars, H.264, sampled at 0.5 s. |

## 2. Appearance and controlled accessibility

| WebKit condition | Article background | Body text | Link |
| --- | --- | --- | --- |
| Off | `#ffffff` | `#242a33` | `#07559c` |
| Adaptive defaults | `#181a1b` | `#e8e6e3` | `#71bdf9` |
| Illustrative palette | `#172b3d` | `#f7ebd4` | `#71bdf9` |
| Background pole alone | `#172b3d` | `#e8e6e3` | `#71bdf9` |
| Text pole alone | `#181a1b` | `#f7ebd4` | `#71bdf9` |
| Brightness 78 | `#131415` | `#b5b3b1` | `#5893c2` |
| Contrast 82 | `#2b2c2d` | `#d5d4d1` | `#74b2e3` |
| Grayscale 55 | `#191a1a` | `#e7e6e5` | `#94b6d1` |
| Sepia 45 | `#1d1c1a` | `#fffbde` | `#a9c7d3` |

Trials with `linkColor`, `saturation`, `warmth` and `imageDimming` left the target samples at adaptive defaults. The public declarations expose none of those fields. Grayscale and sepia are distinct controls. The illustrative palette exercises the two documented poles. It is a test input, and the shipping built-in palettes and contrast recovery UI remain `NOT_RUN`. [Pinned API declarations](https://github.com/darkreader/darkreader/blob/16315ce11428af9350d8924cea09c4066725709d/index.d.ts)

| Controlled sample | Off | Adaptive | Illustrative palette |
| --- | ---: | ---: | ---: |
| Large heading | 14.44:1 | 14.02:1 | 12.27:1 |
| Body text | 14.44:1 | 14.02:1 | 12.27:1 |
| Underlined link | 7.53:1 | 8.61:1 | 7.14:1 |
| Success label | 8.00:1 | 6.98:1 | 6.25:1 |
| Error label | 7.00:1 | 5.37:1 | 4.45:1 |
| Input boundary against article | 5.22:1 | **2.82:1** | 3.41:1 |
| Keyboard focus outline against article | 6.74:1 | **2.76:1** | **2.29:1** |
| SVG series A and B against chart surface | 7.01, 6.28:1 | 8.57, 6.88:1 | 7.11, 5.71:1 |
| Canvas series A and B against chart surface | 7.01, 6.28:1 | **2.49, 2.78:1** | **2.07, 2.31:1** |

Ratios use the observed opaque foreground and adjacent surface colors, with author-drawn canvas series colors verified against an unchanged bitmap. Normal text uses the 4.5:1 threshold, large text 3:1, and relevant non-text controls and graphical distinctions 3:1. Error and success text identify the states, the link stayed underlined, and both charts retained solid and dashed series. Tab reached the input and showed a solid 3 px outline in view. The test had no overlay obscuring that input. The form accepted a selection and submitted the synthetic note. Its checkbox and disabled states survived. The outline and chart contrast failures are **Major** and would block release for controlled adaptive appearance. The focus check covers this field and viewport. Recovery flows, other states and whole-page conformance require separate testing. [WCAG 2.2 §§1.4.1, 1.4.3, 1.4.11, 2.4.7, 2.4.11](https://www.w3.org/TR/WCAG22/)

The photograph, screenshot, artwork and paused video matched the extension-off interior pixel hashes. The canvas bitmap also matched, which explains why CSS recoloring of the chart surface reduced the series contrast. The SVG check icon changed with its CSS foreground. The duplicate photo used as a CSS background kept its URL and computed filter, but its interior hash differed. The measured center pixel moved from `(60, 73, 55)` to `(57, 70, 56)`. The source image's brightness and classification remain unresolved because the sample includes browser compositing. The dimming trial matched the adaptive image samples. No independently classed dimming choice was qualified. The appearance implementation carries the contrast failures and the open dimming requirement, including reliably classified CSS background images. [Appearance implementation (#15)](https://github.com/danielbyon/safari-dark-mode-extension/issues/15)

## 3. Dynamic changes and cleanup

The dynamic action inserts a component, replaces a linked sheet, updates a variable and inline color, edits one CSSOM declaration, changes the open shadow and adopted rules, updates SVG attributes and writes the latest theme color on a same-document URL change. The WebKit snapshot includes the authored reference before rendering, at change completion, 500 ms later, and after disable.

The candidate transformed the inserted node, replacement link, CSS variable, inline change, SVG fill/stroke and open shadow `<style>`. The open shadow text changed from `rgb(193, 187, 179)` to `rgb(127, 206, 234)` and restored to `rgb(20, 94, 120)`, the latest authored color. The ordinary stylesheet's computed background stayed at `rgb(38, 36, 25)` after the site changed its declaration to `rgb(245, 166, 35)`. The adopted stylesheet stayed at `rgb(33, 35, 37)` and restored to the updated `rgb(158, 219, 211)` only at disable. Both stale colors persisted at the extra 500 ms checkpoint. This route has no Stage B MAIN-world helper. The confirmed stale-color paths are **Major** where they can misrepresent dynamic state. Closed shadow content stayed outside the fixture's accessible inspection boundary.

In the delayed run, the page reported renderer `dynamic` and sequence `0` after the site changed the URL and meta tag. The harness held the stylesheet request. After disable it recorded renderer mode cleared and sequence still `0`, then released the request and recorded `1: loaded`. The late sheet applied its authored color, `rgb(195, 231, 250)`. The updated `#badef0` theme color, synthetic input value and focused input survived disable. In the ordinary dynamic run, the site-action click moved focus off the input in both conditions. The harness refocused the input before testing disable. Safari toolbar focus is outside this scripted control.

## 4. Native-dark detection

The harness bundles the internal detector from the pinned source separately from the renderer. It calls the detector three times on the starting state, then once after each site-controlled stylesheet switch. A light page with a dark hero gave `false, false, false, true, false`. Initially native dark gave `true, true, true, false, true`. With default and custom renderer output active, both runs gave `false, false, false, true, false`. The native theme changed through the website's CSS alone. Neither renderer run changed activation in response. Stage C contains no detector orchestration.

A site-authored sheet with class `darkreader` produced a false negative for its genuinely dark page. When the fixture disabled that sheet, detection re-enabled it and made the page dark. This is a confirmed ownership and restoration defect in the separate detector experiment. The finding was **Major** if the detector were adopted. A production detector must exclude only styles positively identified as renderer-owned, preserve existing disabled state, and reevaluate on bounded site signals without reacting to its own writes. Stage C's earlier WordPress fixture covers marker preservation and simulated plugin behavior. [Standalone detector source](https://github.com/darkreader/darkreader/blob/16315ce11428af9350d8924cea09c4066725709d/src/inject/detector.ts) · [Stage C Safari control](native-dark-qualification.md#3-safari-controls) · [Native-dark and stylesheet implementation (#16)](https://github.com/danielbyon/safari-dark-mode-extension/issues/16)

In the explicit-theme control, both inputs started website-dark and the standalone detector returned `true`. Given effective activation Off, the harness left the site's `rgb(34, 48, 68)` article and renderer-off state in place. Given On, the harness called the public API with the custom palette. The article changed to `rgb(27, 38, 54)` and restored to the authored color after disable. These inputs exercise the engine behavior needed by Use My Theme. Resolving the saved preference, gating activation and checking navigation are product-adapter work and remain `NOT_RUN`.

## 5. Frame and resource controls

| WebKit control | Observation | Boundary |
| --- | --- | --- |
| Parent, same-origin native-dark child, nested light child, alternate-port child | The parent could inspect the same-origin child. The alternate-port `contentDocument` was inaccessible. | Browser same-origin policy. Stage C has no `all_frames` or inherited effective-value implementation. |
| Same-origin nested import | `rgb(239, 203, 170)` off, `rgb(94, 54, 18)` active, original restored. | The browser loaded the authored `@import`; the public hook recorded no calls. |
| CORS-readable alternate-port sheet | Anonymous link exposed one CSS rule. The same swatch darkened and restored. | Ordinary CORS/CSSOM, with a fixed response header for the fixture origin. |
| Unreadable alternate-port sheet | Site received HTTP 200 and applied `rgb(223, 246, 229)`. CSSOM threw `SecurityError`. The swatch stayed authored while enabled and the public hook recorded zero calls. | Candidate pre-hook guard. Both origins share one localhost Safari grant. |
| Missing stylesheet | Browser recorded HTTP 404. Adjacent imported and foreign swatches remained usable. The older server on port 4173 also returned 404 for its subframe's unrelated native-theme script. The CSSOM and CORS rows do not depend on that script. | Ordinary site transport. |
| Same-origin URL redirect to alternate port | The original stylesheet applied after HTTP 302. CSSOM threw `SecurityError`, and ordinary page fetch returned `TypeError`. The authored swatch remained usable. | Browser page transport with the extension off. |

Privileged redirect enforcement, nested foreign imports through a permission-aware loader, and permission revocation during a pending privileged read remain `NOT_RUN`. The positive control needs a controlled default-port HTTPS resource whose Safari grant can be varied independently, plus a loader that reports the grant at the time of the read. Keep document authorization, loader denial, guard rejection and browser transport outcomes distinct. No unauthorized rendering or privileged read was observed in these tests. The fixture does not exercise independent denied-frame access. [Pinned candidate guard](https://github.com/darkreader/darkreader/blob/16315ce11428af9350d8924cea09c4066725709d/src/utils/network.ts#L122-L145) · [Safari permissions](https://developer.apple.com/documentation/safariservices/managing-safari-web-extension-permissions) · [Permission-aware frame and resource implementation (#18)](https://github.com/danielbyon/safari-dark-mode-extension/issues/18)

## 6. CSSOM generalization

The [Stage B helper](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/cssom-notifier.js) only notified for `#site-cssom` on the strict fixture. The proposed follow-up covered already-managed node-owned `<style>` and readable `<link>` sheets. It called for tracking the owning sheet for `CSSStyleSheet.insertRule` and `deleteRule`, nested `CSSGroupingRule` rule changes, and rule-backed `CSSStyleDeclaration` mutations through `setProperty`, `removeProperty`, `cssText` and direct property setters. Each operation would need a separate Safari check. The existing DOM watcher still handles markup, link replacement and inline style attributes. The proposal reserved a separate experiment for constructible sheets covering `replace`, `replaceSync`, and `adoptedStyleSheets` changes across the document and open shadow roots. They have no `ownerNode` to map directly to the existing stylesheet manager. A closed shadow root or unreadable sheet remains outside this scope.

In WebKit 2388, these methods and setters were present and configurable. The direct `backgroundColor` setter belongs to `CSSStyleProperties`, while `cssText` belongs to `CSSStyleDeclaration`. The document and shadow root expose separate `adoptedStyleSheets` setters. The experiment read descriptors. Property assignments, in-place array mutations and wrapper behavior on shipping Safari remained unmeasured. [WebKit CSSOM surface](comparison-data/cssom-surface.json)

The page can forge, suppress or replace its own notification wrappers. An isolated receiver should treat every signal as an untrusted invalidation hint, inspect only sheets already authorized and managed by the current document and renderer session, coalesce work and cap its size, and cancel subscriptions and callbacks at disable or revocation. A page signal carries no authority over a URL, frame, privilege, or activation decision. The proposal kept fetch and eligibility independent. The production work belongs to Issue #16. [Stage B bounded implementation and Safari observations](cssom-qualification.md) · [Stylesheet refresh (#16)](https://github.com/danielbyon/safari-dark-mode-extension/issues/16)

## 7. Comparison at the Stage C checkpoint

| Safari condition | Status at this checkpoint |
| --- | --- |
| Renderer off | Light comparison fixture observed in the isolated lab. The existing Adblock Plus toolbar item was visible. |
| Exact Stage C | Installed registration verified in the lab. The new fixture's manual enable/disable pair is `NOT_RUN`. The earlier Stage C Safari controls remain valid. |
| Dark Reader for Safari 2.2.0 (38) | Installed. Safari shows an existing localhost Allow setting. Rendering comparison `NOT_RUN`. |
| Noir 2026.2.4 (369) | Installed. Safari shows localhost Ask. Rendering comparison `NOT_RUN`, pending approval for a temporary local grant. |
| Public sites | All conditions `NOT_RUN`. |

Safari returned to the owner's active Personal window before the comparison resumed. The lab settings were inspected without changing site grants. The planned comparison called for the same lab profile with one renderer enabled at a time. The owner later ended further competitor and public-site comparisons. [Comparison closeout](comparative-qualification.md#10-owner-approved-closeout)

The comparison did not change the strict-CSP package, popup path, preview gate or engine. Safari screen-recorded flashes, first correct content and time to visible restoration remain `NOT_RUN`.

### Resource measurements

Each WebKit condition ran in its own browser. It included one cold and three warm page navigations, followed by one run of 30 site-action batches at one-second intervals, 30 seconds idle and 30 seconds after disable. Off used the same final window without a renderer to disable. Off ran first in this pairing. The local fixture allowed caching of comparison content for the warms. The reported action delay starts at the Playwright click and ends at the stylesheet-load marker and a `requestAnimationFrame` callback. The load measurement ends two callbacks after activation for the candidate and after fixture readiness for off. Those results include harness overhead. They do not measure input-to-visible response, first correct color, or flash duration.

| Timing | Off | Stage C UMD |
| --- | ---: | ---: |
| Cold first contentful paint | 135 ms | 130 ms |
| Warm first contentful paint, median (range) | 27 ms (26–28) | 27 ms (27–29) |
| Cold navigation through the final callback | 176 ms | 191 ms |
| Warm navigation through the final callback, median (range) | 71 ms (69–73) | 95 ms (90–97) |
| Site-action automation time, median (range of 30) | 46.4 ms (27.1–82.4) | 48.2 ms (37.7–77.1) |

`ps` sampled cumulative CPU time and RSS once a second. The aggregate includes the launcher, browser, and the new WebKit WebContent, Networking and GPU services from this Playwright build. WebContent counts are shown separately. The selected PIDs were stable during each measured condition. System video services, Safari processes and per-extension attribution are outside the sample. Aggregate RSS can count shared pages twice. CPU values are CPU seconds added over each 30-second window.

| Window | Off aggregate RSS peak/end | Stage C aggregate RSS peak/end | Off/Stage C aggregate CPU | Off/Stage C WebContent CPU |
| --- | ---: | ---: | ---: | ---: |
| 30 actions | 389.8 / 389.8 MiB | 416.6 / 416.6 MiB | 0.71 / 1.59 s | 0.42 / 0.97 s |
| Idle | 389.9 / 387.4 MiB | 412.7 / 412.7 MiB | 0.02 / 1.05 s | 0.02 / 0.66 s |
| After disable | 387.4 / 387.4 MiB | 413.1 / 412.5 MiB | 0.01 / 0.08 s | 0.01 / 0.04 s |

WebContent peaked at 136.5 MiB off and 154.7 MiB with Stage C during the 30 actions. After the final window it held 135.9 and 154.6 MiB. The idle CPU difference warrants a matched Safari run if this engine advances. A single paired process run cannot attribute that difference to a named observer or explain why RSS stays elevated.

The CPU fixture does not repeatedly detach shadow trees. A separate Node 26.14.0/jsdom forced-GC control removed 40 already rendered shadow hosts, retaining only weak references. Stage C kept all 40 host/root/child groups reachable through 12 collections while active and another 12 after disable. All 40 groups cleared in the renderer-off control. An earlier experiment on distinct bundles and a smaller fixture found release after disable. The current run establishes reachability in this harness and extends the [historical retention finding](restoration-followup.md#2-restoration-and-adapter-corrections). Safari memory impact and the responsible ownership path remain unresolved.

### Archived WebKit measurement method

The Stage C recipe specified `playwright@1.65.1`, `pngjs@7.0.0`, `esbuild@0.28.1` and Playwright’s bundled WebKit. Its inputs were the installed Stage C UMD or a byte-identical rebuild, the detector from the pinned upstream source, and the two localhost fixture servers on ports 4173 and 4174. The commands, including the detector build flags, are preserved with the research package. [Original command sequence](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/comparison-qualification.md#reproduce-the-webkit-controls) · [Rendering measurement script](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/measure-comparison.mjs) · [CPU and RSS measurement script](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/measure-comparison-cost.mjs)

The cost method called for exclusive use of that Playwright WebKit build. The JSON files contain content hashes for the article, script and stylesheet used by both runs. The rendering run also records preflight hashes for fixture assets and the actual port 4173 and 4174 frame response bodies. Redirects have no body hash. Preflight hashes do not authenticate the individual browser media ranges or the held stylesheet response. The separate CORS page's response is outside the frame trace. The standalone detector's bundle SHA-256 was `832b9ea4e1c817d1e73773b8ebccf18732b9a8163e2334564e8955474a8e3ba3`.

[Rendering observations](comparison-data/observations.json) · [CPU and RSS samples](comparison-data/cost.json) · [Shadow reachability results](comparison-data/shadow-reachability.json) · [Archived shadow reachability method](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/comparison-data/shadow-reachability.mjs) · [Off screenshot](comparison-data/article-off.png) · [Adaptive screenshot](comparison-data/article-adaptive.png)

### Validation and review

Lint, type checking and all 71 local tests passed. The scratch build reproduced the nine-file Stage C package. Crobat, a separate non-authoring Codex execution, verified the cumulative probe and fixture source. Sableye independently verified the video, held-response and provenance corrections against the final 57-file source inventory. Both reviews kept report prose outside the verified source scope. Sableye recorded the residual trace gaps described above. The two review files, `/tmp/issue4-comparison-crobat.md` and `/tmp/issue4-comparison-sableye.md`, were local to the recording host and are nonportable. [Archived review account](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/comparison-qualification.md#validation-and-review)

At this comparison checkpoint, Issue #4 remained open. The [archived candidate audit](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/plans/rendering-candidate-audit.md#6-measured-stage-c-decision) records the per-requirement recommendation, patch cost and decision gates used at the time.
