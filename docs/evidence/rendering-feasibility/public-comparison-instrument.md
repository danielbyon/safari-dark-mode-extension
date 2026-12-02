# Public-site comparison instrument

## 1. Candidate and corpus

The disposable **Public Site Renderer Comparison** instrument packages the frozen Stage C UMD. It uses the same ordinary theme and direct popup-to-content message flow. The original extension remains the baseline for localhost. The instrument's renderer can run only after a manual Enable in an eligible top-level document.

| Comparison URL | Allowed in-document actions |
| --- | --- |
| [Wikipedia Color vision, revision 1388237252](https://en.wikipedia.org/w/index.php?title=Color_vision&oldid=1388237252) | Section anchors on that revision. |
| [MDN HTML input element](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/input) | Section anchors on the English reference. |
| [OpenStreetMap London](https://www.openstreetmap.org/#map=15/51.5074/-0.1278) | Standard layer at zoom 15 or 16 within the central London bounds. |

The manifest lists exactly three HTTPS hosts and the corresponding paths. Safari grants access at host scope. The adapter separately checks the origin, path, Wikipedia revision query and OpenStreetMap state. Its content entry point does not register a receiver on the wrong document. The renderer source is embedded byte for byte within a deferred initializer. The raw UMD copy is kept in the artifact for hash verification. No privileged loader, relay or additional API permission is declared.

The adapter requires the browser's Navigation API. It disables and retires the document when navigation leaves the approved state, and rechecks the actual URL when handling every popup command. Leaving the document also retires it. A page restored from the back-forward cache may require a reload before another run. The three page definitions are intentionally narrower than site rules. This load path does not establish the shipping Safari extension-world behavior. [Safari Navigation API support](https://webkit.org/blog/17640/webkit-features-for-safari-26-2/)

## 2. Build and host checks

From `Probes/WebsiteRenderer`, run `node scripts/build-public-comparison.mjs`. The command creates a new scratch package and prints its path. It uses the existing renderer replay and verifies the frozen hash before packaging.

| Object | SHA-256 |
| --- | --- |
| Frozen Stage C package | `a1a6cc933fca1eed969190be6eac4589f9ee0bdb2ab582eaa169c3bccfa76b36` |
| Frozen and derivative renderer | `8aa65305c4622f401acb60d3d42228f6659eb66e570e5997ead233d58a930906` |
| Derivative manifest | `5e68add0fe3a1b56a485f67d9d98874fc498b71aad4e56b0adaeff5cd842e695` |
| Initial derivative seven-file package | `2b54f4f0b302b6f539b9b96cf70b7298a44d6d9c1dea252fb8976ae2677b97ed` |
| Corrected derivative seven-file package | `012e498ea0ca11f7052f544c61011d58186cd2b602e092594a55f321a618bd39` |

Lint, JavaScript type checking of the existing typed scripts, and all 76 Node tests passed. The new tests cover exact manifest match scope, renderer byte equality, ordinary/manual activation, document scope, missing navigation support, top-level execution, delivery withheld by a simulated host gate, navigation retirement, and restoration of authored metadata and inline styling. A failed Enable now attempts teardown. If Disable throws, the adapter retires the document and rejects further commands. The new regression reproduced the partial-setup failure on the first adapter and passed after the correction. A WebKit 2388 test of the initial package served synthetic responses at the pinned URLs. An approved anchor retained rendering, a same-document revision change disabled it synchronously, a later activation command was rejected, and fresh load of the wrong revision registered no receiver. That test used browser navigation events and a mocked extension message receiver. Safari host-grant enforcement is `NOT_RUN` until the instrument can be tested in the Isolation Lab.

## 3. Frozen renderer cleanup finding

An independent review found that the inherited inline proxy restores original prototype descriptors unconditionally. A synthetic WebKit test with the corrected derivative reproduced the effect. When inline scripts could run, Enable wrapped `CSSStyleSheet.prototype.insertRule`, the site's newer wrapper replaced it, and Disable removed the site's wrapper. The same test under the existing strict script restriction rendered, left the descriptor unwrapped, and preserved the site's newer wrapper through Disable. This is a **Major** website-state restoration defect where the inline proxy can run. It does not require the new adapter to exist. No live website method replacement was exercised.

Logged-out HTTP preflight on December 1, 2026 returned 200 at all three pinned paths. The Wikipedia revision's effective script directive included unsafe-inline without a nonce or hash. MDN and OpenStreetMap returned nonce or hash restrictions without unsafe-inline for script elements. These are server responses outside Safari. The first Lab check should verify the final document and actual policy before Enable. Hold the candidate's Wikipedia Enable for owner disposition of the inherited cleanup defect. The earlier strict-CSP CSSOM limitation still applies when the proxy is blocked. The raw proxy capture and earlier cumulative review were stored on the recording host at /tmp/public-comparison-proxy-check.json and /tmp/public-comparison-lucario.md. These files are not committed or portable; the observations used here are summarized in this report.

If the owner approves a later renderer correction, the smallest candidate change is to restore a descriptor only while the installed wrapper still owns it. A regression should preserve a later site replacement and prove that normal cleanup still restores the original descriptor when the wrapper remains installed. The frozen renderer contains no such change.

## 4. Safari status

Safari was on Personal at the profile check. The owner was asked to foreground the existing Safari Receiver Isolation Lab. No browser settings or website permissions changed. Stage D comparative rendering and resource measurements and Stage E installation and public-site measurements are `NOT_RUN`. The URLs above are planned entry points. Record the actual final URL, equivalent logged-out state and comparator settings in the Lab before measuring.

| Shipping Safari measurement | Renderer off | Candidate | Dark Reader 2.2.0 (38) | Noir 2026.2.4 (369) |
| --- | --- | --- | --- | --- |
| Local form, focus, charts and media | Prior light baseline observed | `NOT_RUN` for the comparative fixture | `NOT_RUN` | `NOT_RUN` |
| Local CSSOM, adopted sheets, native theme and restoration | `NOT_RUN` for matched run | `NOT_RUN` for matched run | `NOT_RUN` | `NOT_RUN` |
| Local first correct frame, flashes, restoration and resource use | `NOT_RUN` | `NOT_RUN` | `NOT_RUN` | `NOT_RUN` |
| Wikipedia revision, MDN input and OpenStreetMap London | `NOT_RUN` | `NOT_RUN` for the derivative | `NOT_RUN` | `NOT_RUN` |

Earlier Safari safety controls and WebKit measurements remain in the [comparison record](comparison-qualification.md). The controlled adaptive contrast failures, stale CSSOM and adopted-sheet values and detached-shadow retention remain open. This checkpoint adds no Safari performance estimate.

Independent HTTPS resource authorization remains `NOT_RUN`. There is no supplied existing trusted default-port HTTPS service with independent document, frame and stylesheet grants. The earlier [authorization proposal](comparative-qualification.md#4-https-authorization-proposal) still applies.

## 5. Review record

Local Cubic reported that repository context was unavailable. Lucario independently reconstructed the first package and identified the inherited proxy defect and partial-setup recovery gap. Banette verified the recovery correction against both package versions, independently checked the failed-Enable regression, and confirmed that the corrected package kept the same manifest and embedded renderer bytes. The earlier reports and package inventory were stored on the recording host at /tmp/public-comparison-lucario.md, /tmp/public-comparison-correction-banette.md, and /tmp/public-renderer-corrected-package.sha256. They are not committed or portable; this section preserves the findings without presenting those paths as repository evidence.

## 6. Current artifact and manual measurement checklist

The authorized public package is `a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282`, with corrected renderer `837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13`. The bounded localhost Safari pass for package `9e18b056d1cd245172dd09a960eb9bc8b7a9536b5ab15600baea5da1ee5d7d58` is accepted. The public package's exact host scope remains the three listed origins. Do not add hosts or permissions. The Computer Use surface refused public URLs, so the public pages were not opened through automation.

The Lab Start Page previously showed the corrected localhost candidate. The owner has since reported enabling Dark Reader and Noir in that profile. Safari returned to Personal during follow-up, so their current Lab state and localhost grants could not be verified. Before running the list, confirm the Lab is active and each comparator has only the approved localhost access. Do not change Noir Web Apps or unrelated extension settings. If Noir cannot be isolated with its current Web Apps state, mark Noir `NOT_RUN` and record the warning.

1. **Set up the four conditions.** Use extension off, the corrected candidate alone, Dark Reader for Safari alone, and Noir alone. Keep the viewport, page state and account state the same. Confirm the public candidate package hash before use. Allow only the three exact hosts in its manifest if Safari requests site access. Do not broaden access.
2. **Run the localhost controls.** On `http://localhost:4174/fixture.html?comparison=1`, capture the same article, form, focus, chart and media state in each condition. Record body/background/link colors, input and focus usability, SVG/canvas appearance, image and video fidelity, CSSOM response to the fixture's website update, and the final authored state after disabling the renderer. On `http://localhost:4174/fixture-csp.html`, record the two site-owned sentinels before and after reload. For the independent Dark Reader check, keep the candidate and Noir off, enable Dark Reader alone, reload and check both sentinels, then turn Dark Reader off and reload. Record whether each sentinel disappears and returns. Do not investigate the unresolved popup delivery failure.
3. **Run the three public pages.** Use the pinned Wikipedia revision, the English MDN input reference and OpenStreetMap Standard layer at central London zoom 15 or 16. Repeat the same four conditions on the same page state. Capture one screenshot per condition and site. Record readable text and links, form focus where present, map and media fidelity, dynamic appearance changes, and restoration after disabling the selected renderer. Keep Wikipedia at revision `1388237252` and do not navigate outside the approved page definitions.
4. **Record performance where the existing tools expose it.** For each available condition, record time to settled appearance, visible flash, response to one website update, CPU and memory only when the same Safari measurement is available for all compared conditions. Otherwise mark that measure `NOT_RUN` with the missing instrumentation or comparator stated. Do not treat the WebKit CPU/RSS sample as Safari data.
5. **Return one combined result.** For every site and condition, report the observed appearance, accessibility and functional changes, restoration, flash and responsiveness, CPU/RSS status, and evidence filename. Include the Dark Reader sentinel sequence and the Noir Web Apps warning. Leave absent or confounded conditions marked `NOT_RUN`.

The existing instrument measured extension off and direct corrected UMD rendering in WebKit 2388. It cannot load Dark Reader for Safari or Noir. Safari CPU/RSS and first-correct-frame timing remain `NOT_RUN`. The earlier sentinel result is not an independent Dark Reader reproduction because Noir remained on. The popup delivery failure is preserved without another implementation investigation. The comparative status and engine recommendation are in the [current comparison checkpoint](comparative-qualification.md#8-current-comparison-checkpoint).

## 7. Public-site status: 2026-12-02

The authorized public-site package remains SHA-256 `a4417b3d8dc309d829cbd8ba73c8c8bf1fb51e38f38cf6db1b363bdacc273282`. The three public-site comparisons are `NOT_RUN`; no owner-operated measurements were returned in this checkpoint. Use the consolidated manual procedure in Section 6 for the pinned Wikipedia revision, the English MDN input reference and the OpenStreetMap Standard layer.

Record equivalent page state and viewport for extension off, the candidate, Dark Reader and Noir. Capture settled appearance, site-owned state after disable, visible flashes and responsiveness. Record CPU or memory only where the existing tools expose comparable values; otherwise enter `NOT_RUN` with the measurement limitation. No new public-site grants were requested or accepted.

## Supported fixture topology and recovery

The supported comparison topology uses loopback ports 4173 and 4174. Port 4173 serves the fixture and its alternate-origin resources; port 4174 serves the comparison page. The cross-port frame, redirect, CORS, and CSP controls use these fixed ports, and both share the localhost Safari grant. The fixture servers bind to loopback only.

The optional custom-port setting does not provide a general replacement topology. Basic routes can run on another port, but cross-port controls still reference port 4173. The earlier P2 custom-port finding is nonmaterial for the supported two-port setup; do not describe arbitrary-port comparison as supported.

After an eligibility denial, the current popup instance keeps Enable disabled. Closing and reopening the popup creates a fresh instance and requests current page state. Source inspection indicates that the button becomes available again when the content receiver responds. This is a recovery path, not a qualification result: no dedicated reopening test or Safari control verified it, and it does not prove authorization enforcement for a directly submitted command.

The public-comparison builder also replaces one exact popup message in generated source. The earlier P3 finding is limited to stale unavailable-page copy if that source text changes. It does not affect rendering or access boundaries and remains a nonmaterial frozen-tooling limitation.
