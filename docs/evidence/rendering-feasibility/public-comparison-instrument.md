# Public-site comparison instrument

## 1. Candidate and corpus

Sections 1–5 describe the derivative built from the Stage C renderer. Section 6 records the later corrected package and the study plan. The owner ended public-site comparisons with all three pages `NOT_RUN`.

The disposable **Public Site Renderer Comparison** instrument packaged the frozen Stage C UMD. It used the same ordinary theme and direct popup-to-content message flow. The original extension was the baseline for localhost. The instrument's renderer could run only after a manual Enable in an eligible top-level document.

| Comparison URL | In-document actions allowed by the study |
| --- | --- |
| [Wikipedia Color vision, revision 1388237252](https://en.wikipedia.org/w/index.php?title=Color_vision&oldid=1388237252) | Section anchors on that revision. |
| [MDN HTML input element](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/input) | Section anchors on the English reference. |
| [OpenStreetMap London](https://www.openstreetmap.org/#map=15/51.5074/-0.1278) | Standard layer at zoom 15 or 16 within the central London bounds. |

The manifest lists exactly three HTTPS hosts and the corresponding paths. Safari grants access at host scope. The adapter separately checks the origin, path, Wikipedia revision query and OpenStreetMap state. Its content entry point does not register a receiver on the wrong document. The renderer source is embedded byte for byte within a deferred initializer. The raw UMD copy is kept in the artifact for hash verification. No privileged loader, relay or additional API permission is declared.

The adapter requires the browser's Navigation API. It disables and retires the document when navigation leaves the approved state, and rechecks the actual URL when handling every popup command. Leaving the document also retires it. A page restored from the back-forward cache may require a reload before another run. The three page definitions are intentionally narrower than site rules. This load path does not establish the shipping Safari extension-world behavior. [Safari Navigation API support](https://webkit.org/blog/17640/webkit-features-for-safari-26-2/) · [Archived public comparison adapter](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/public-comparison.js)

## 2. Build and host checks

The archived build command was `node scripts/build-public-comparison.mjs`, run from the research package. It replayed the renderer patches, checked the frozen hash and printed the path of a new scratch package. Those generated directories were local to the recording host. [Archived package directory](https://github.com/danielbyon/safari-dark-mode-extension/tree/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer) · [Public comparison builder](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/build-public-comparison.mjs)

| Object | SHA-256 |
| --- | --- |
| Frozen Stage C package | `a1a6cc933fca1eed969190be6eac4589f9ee0bdb2ab582eaa169c3bccfa76b36` |
| Frozen and derivative renderer | `8aa65305c4622f401acb60d3d42228f6659eb66e570e5997ead233d58a930906` |
| Derivative manifest | `5e68add0fe3a1b56a485f67d9d98874fc498b71aad4e56b0adaeff5cd842e695` |
| Initial derivative seven-file package | `2b54f4f0b302b6f539b9b96cf70b7298a44d6d9c1dea252fb8976ae2677b97ed` |
| Corrected derivative seven-file package | `012e498ea0ca11f7052f544c61011d58186cd2b602e092594a55f321a618bd39` |

Lint, JavaScript type checking of the existing typed scripts, and all 76 Node tests passed. The new tests cover exact manifest match scope, renderer byte equality, ordinary/manual activation, document scope, missing navigation support, top-level execution, delivery withheld by a simulated host gate, navigation retirement, and restoration of authored metadata and inline styling. A failed Enable now attempts teardown. If Disable throws, the adapter retires the document and rejects further commands. The new regression reproduced the partial-setup failure on the first adapter and passed after the correction. A WebKit 2388 test of the initial package served synthetic responses at the pinned URLs. An approved anchor retained rendering, a same-document revision change disabled it synchronously, a later activation command was rejected, and fresh load of the wrong revision registered no receiver. That test used browser navigation events and a mocked extension message receiver. Safari host-grant enforcement was `NOT_RUN` for this instrument.

## 3. Frozen renderer cleanup finding

An independent review found that the inherited inline proxy restores original prototype descriptors unconditionally. A synthetic WebKit test with the corrected derivative reproduced the effect. When inline scripts could run, Enable wrapped `CSSStyleSheet.prototype.insertRule`, the site's newer wrapper replaced it, and Disable removed the site's wrapper. The same test under the existing strict script restriction rendered, left the descriptor unwrapped, and preserved the site's newer wrapper through Disable. This is a **Major** website-state restoration defect where the inline proxy can run. It does not require the new adapter to exist. No live website method replacement was exercised.

Logged-out HTTP preflight on December 1, 2026 returned 200 at all three pinned paths. The Wikipedia revision's effective script directive included unsafe-inline without a nonce or hash. MDN and OpenStreetMap returned nonce or hash restrictions without unsafe-inline for script elements. These responses came from outside Safari. The planned Lab check called for verification of the final document and actual policy before Enable. Wikipedia activation was on hold for the Stage C derivative because its inline proxy could remove a later site wrapper. The strict-CSP CSSOM limitation still applied where the proxy was blocked. The raw capture and cumulative review were nonportable host files (`/tmp/public-comparison-proxy-check.json` and `/tmp/public-comparison-lucario.md`). [Archived account of the defect and hold](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/public-comparison-instrument.md#3-frozen-renderer-cleanup-finding)

The proposed correction would restore a descriptor only while the installed wrapper still owned it. The proposed regression covered both a later website replacement and ordinary cleanup while the renderer wrapper remained installed. The Stage C derivative contained no such change. The authorized public package in section 6 superseded that derivative and its Wikipedia hold. It carried the corrected inline proxy, but it was never activated on Wikipedia, MDN or OpenStreetMap. [Corrected package identities](proxy-restoration-qualification.md#1-artifact-identities) · [Correction and regression evidence](proxy-restoration-qualification.md#2-correction-and-regression-evidence)

## 4. Safari status

Safari was on Personal at the profile check. The owner was asked to foreground the existing Safari Receiver Isolation Lab. No browser settings or website permissions changed. Stage D comparative rendering and resource measurements and Stage E installation and public-site measurements were `NOT_RUN` at this checkpoint. The planned study specified the actual final URL, equivalent logged-out state and comparator settings in the Lab for each entry point.

| Shipping Safari measurement | Renderer off | Candidate | Dark Reader 2.2.0 (38) | Noir 2026.2.4 (369) |
| --- | --- | --- | --- | --- |
| Local form, focus, charts and media | Prior light baseline observed | `NOT_RUN` for the comparative fixture | `NOT_RUN` | `NOT_RUN` |
| Local CSSOM, adopted sheets, native theme and restoration | `NOT_RUN` for matched run | `NOT_RUN` for matched run | `NOT_RUN` | `NOT_RUN` |
| Local first correct frame, flashes, restoration and resource use | `NOT_RUN` | `NOT_RUN` | `NOT_RUN` | `NOT_RUN` |
| Wikipedia revision, MDN input and OpenStreetMap London | `NOT_RUN` | `NOT_RUN` for the derivative | `NOT_RUN` | `NOT_RUN` |

Earlier Safari safety controls and WebKit measurements remain in the [comparison record](comparison-qualification.md). The controlled adaptive contrast failures, stale CSSOM and adopted-sheet values and detached-shadow retention remain open. This checkpoint adds no Safari performance estimate.

Independent HTTPS resource authorization remains `NOT_RUN`. The study lacked a trusted default-port HTTPS service with independent document, frame and stylesheet grants. The proposed controls carry forward to the production implementation and integrated qualification. [Historical authorization proposal](comparative-qualification.md#4-https-authorization-proposal) · [Frame and resource implementation (#18)](https://github.com/danielbyon/safari-dark-mode-extension/issues/18) · [Integrated qualification (#12)](https://github.com/danielbyon/safari-dark-mode-extension/issues/12)

## 5. Review record

Local Cubic reported that repository context was unavailable. Lucario independently reconstructed the first package and identified the inherited proxy defect and partial-setup recovery gap. Banette verified the recovery correction against both package versions, independently checked the failed-Enable regression, and confirmed that the corrected package kept the same manifest and embedded renderer bytes. The reports and package inventory were nonportable files on the recording host (`/tmp/public-comparison-lucario.md`, `/tmp/public-comparison-correction-banette.md` and `/tmp/public-renderer-corrected-package.sha256`). [Archived account of both reviews](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/public-comparison-instrument.md#5-review-record)

## 6. Archived manual measurement checklist

The authorized public package was `a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282`, with corrected renderer `837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13`. The bounded localhost Safari pass for package `9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58` was accepted. The public package was limited to the three listed hosts. The Computer Use surface refused public URLs, so the public pages were not opened through automation.

The Lab Start Page had shown the corrected localhost candidate. The owner then reported enabling Dark Reader and Noir in that profile. Safari returned to Personal during follow-up, and the Lab state and localhost grants could not be rechecked. The checklist required confirmation of the Lab profile and approved localhost access, with Noir Web Apps and unrelated settings left alone. An unisolated Noir condition was to be recorded as `NOT_RUN` with its warning. The following were planned controls. The comparison record identifies which observations the owner actually obtained. [Original owner-operated checklist](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/public-comparison-instrument.md#6-current-artifact-and-manual-measurement-checklist) · [Recorded localhost results](comparative-qualification.md#9-localhost-comparison-2026-12-02)

1. The four conditions were extension off, corrected candidate alone, Dark Reader for Safari alone, and Noir alone, each with the same viewport, page and account state. The protocol called for checking the public package hash and limited any requested access to the three hosts in its manifest.
2. The localhost comparison specified `http://localhost:4174/fixture.html?comparison=1` for body, background and link colors, form and focus usability, SVG and canvas, image and video fidelity, CSSOM response to a website update, and authored state after disable. At `http://localhost:4174/fixture-csp.html`, the plan called for recording the two site-owned sentinels before and after reload. The independent Dark Reader control specified the candidate and Noir off, then a reload with Dark Reader alone and another with it off to check whether each sentinel disappeared and returned. The popup failure was outside that sequence. [Archived comparison fixtures](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#rendering-comparison-fixtures)
3. The public comparison specified Wikipedia revision `1388237252`, the English MDN input reference and OpenStreetMap’s Standard layer in central London at zoom 15 or 16. Each condition called for the same page state and one screenshot per site, covering readable text and links, form focus where present, map and media fidelity, dynamic changes, and restoration after disable. Navigation was limited to the approved page definitions.
4. The timing and resource controls called for time to settled appearance, visible flash, response to one website update, CPU and memory where the same Safari measure was available for all compared conditions. Missing instrumentation or comparators called for `NOT_RUN`. The WebKit CPU/RSS samples apply only to the direct UMD run.
5. The planned output was one site-by-condition record of appearance, accessibility, function, restoration, flash, responsiveness, CPU/RSS status and evidence filename. It called for the Dark Reader sentinel sequence, the Noir Web Apps warning and `NOT_RUN` for absent or confounded conditions.

The existing instrument measured extension off and direct corrected UMD rendering in WebKit 2388. It cannot load Dark Reader for Safari or Noir. Safari CPU/RSS and first-correct-frame timing remain `NOT_RUN`. The earlier sentinel result is not an independent Dark Reader reproduction because Noir remained on. The popup delivery failure is preserved without another implementation investigation. The comparative status and engine recommendation are in the [comparison checkpoint before the Noir-only run](comparative-qualification.md#8-comparison-checkpoint-before-the-noir-only-run).

## 7. Public-site status: 2026-12-02

The authorized public-site package had SHA-256 `a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282`. The pinned Wikipedia revision, English MDN input reference and OpenStreetMap Standard layer all remain `NOT_RUN`. No owner-operated measurements were returned.

The owner ended further Issue #4 public-site and competitor comparison work. No new public-site grants were requested or accepted. Issue #8 defines the product gates and Issue #12 qualifies the integrated candidate. [Owner’s comparison disposition](comparative-qualification.md#10-owner-approved-closeout) · [Product gates (#8)](https://github.com/danielbyon/safari-dark-mode-extension/issues/8) · [Integrated qualification (#12)](https://github.com/danielbyon/safari-dark-mode-extension/issues/12)

## Supported fixture topology and recovery

The archived comparison topology used loopback ports 4173 and 4174. Port 4173 serves the fixture and its alternate-origin resources; port 4174 serves the comparison page. The cross-port frame, redirect, CORS, and CSP controls use these fixed ports, and both share the localhost Safari grant. The fixture servers bind to loopback only. [Archived fixture server](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/serve-fixtures.mjs)

The optional custom-port setting does not provide a general replacement topology. Basic routes can run on another port, but cross-port controls still reference port 4173. The earlier P2 custom-port finding is nonmaterial for the supported two-port setup. Arbitrary-port comparison was outside the tested topology.

After an eligibility denial, the probe popup kept Enable disabled for that instance. Closing and reopening the popup creates a fresh instance and requests current page state. Source inspection indicates that the button becomes available again when the content receiver responds. No dedicated reopening test or Safari control verified this recovery path. Authorization of a directly submitted command also remained unqualified. [Archived popup source](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/popup.js)

The [archived public comparison builder](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/scripts/build-public-comparison.mjs) also replaces one exact popup message in generated source. The earlier P3 finding is limited to stale unavailable-page copy if that source text changes. It does not affect rendering or access boundaries and remains a nonmaterial frozen-tooling limitation.
