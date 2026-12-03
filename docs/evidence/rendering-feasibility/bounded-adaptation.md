# Issue #4 bounded renderer adaptation

## 1. Candidate

The original probe worktree was `/Users/daniel/.codex/worktrees/issue-4-rendering-feasibility/safari-dark-mode-extension`. The branch was `codex/issue-4-rendering-feasibility` at `55a66648b0777bf2459c7f9c3b65bae1478410ab`. The policy pin is release `2026.11.27` at `a536fa90a473c346ac5df8b12125a6d2e877ee78`. The preceding runs are recorded in the [initial checkpoint](initial-checkpoint.md) and [integration follow-up](integration-safety-followup.md).

| Object | SHA-256 |
| --- | --- |
| [Pristine Dark Reader 4.9.135 UMD](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/darkreader.js) | `6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937` |
| Interim adapted UMD, generated locally as `dist/vendor/darkreader.js` ([recorded inventory](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/bounded-adaptation.md#1-candidate)) | `7caa1a01dbb68b38c9ccc953e9a68c13453e48d033191db5cacefd2c00bd9e38` |
| Upstream TypeScript patch | `508412a638990c9a5ef9edd9bc54331d83a316c124f1ce8d6b433de079064ae4` |
| Generated bundle patch | `a868ee0ea5a704e93b0bd6fa79197b72a40af23c49267184fdabc6e0bbfc9c38` |
| [Package lock](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/package-lock.json) | `eebf35eb9ab8e0f43af1add90f7772c9f49568b07d89820b6c04a3d30ba58952` |
| Manifest | `7671dcfc6efe5dd74dff7d721c2989df7554be788f17892c9f1e72b2a1b81018` |
| Extension tree, eight files | `a1a6f5d1bd8f9013680c835236b26afa1c5736c24920a45eae2138660ddf50b9` |
| Probe source tree, 34 files excluding `dist/` and `node_modules/` | `417eb1d26215b3b654189005de7e695d026d2491358288a9d123cba49a2321ff` |

The tree digest hashes a list of each file’s lowercase SHA-256, two spaces, relative path, and LF, sorted by relative path. There were no tracked modifications at this checkpoint. The upstream patch has 233 additions and 192 deletions across five TypeScript files. The separately derived UMD patch contains the corresponding build output. The probe and its package retained the MIT and upstream notices. The generated package was local to the recording host. Its table of hashes identifies this intermediate build. The archive's replay instructions cover the later retained stages. [Interim artifact record](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/bounded-adaptation.md#1-candidate) · [Archived renderer provenance](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#renderer-provenance) · [MIT notice](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/DARK_READER_LICENSE.txt)

## 2. Regression evidence

Before the corrections, the 20 focused renderer and adapter tests reported 17 assertion failures and three passes. The renderer tests used the pristine UMD, whose source and packaged hashes both matched. They reproduced marker adoption or deletion, colliding shadow styles, leaked inline state, site metadata overwrites, stale state across cycles, and popup activation despite synthetic gates. The eligible explicit preview and the ordinary activation control also establish which routes should still render.

Two follow-up tests failed on the first adaptation. Disable restored a stale declaration after the site changed its CSS priority, and an element with no authored `style` attribute acquired an empty one after cleanup. Both cases passed after the correction.

After the corrections, all 22 focused tests passed, and both the macOS Node 26 and Linux Node 24 runs of `npm run check` passed lint, type checking, all 46 tests, and the package build. Linux used Node 24.23.0 in the `node:24-bookworm` image with a clean `npm ci`. Hosted GitHub Actions was `NOT_RUN` for this uncommitted candidate. The local coverage report was 93.44% lines, 85.98% branches, and 96.55% functions for the instrumented modules, including the test helper. It excludes the third-party renderer evaluated in jsdom, the fixtures running in Safari, and the build entry point.

A local check also evaluated the generated content scripts in manifest order with the real packaged renderer and a mocked browser message listener. The eligible explicit preview generated the filter rule for the marked element. All three synthetic gates blocked both automatic preview and popup activation. Saved Off and native dark each blocked ordinary activation, and the eligible ordinary route enabled the renderer without the preview-specific rule. This check confirms generated CSS and route behavior in jsdom. Section 3 records the later visual check on localhost with Safari’s existing grant.

The pinned upstream commit `16315ce11428af9350d8924cea09c4066725709d` produced the original npm digest with its locked dependencies and `npm run api`. Applying this checkpoint’s source patch to those pinned source files and repeating that build reproduced the packaged patched bytes exactly. The probe build used the audited UMD and bundle patch without downloading upstream code. The frozen README describes the build and patch replay for the stages retained in the archive. [Archived build and maintenance method](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#renderer-provenance)

This UMD never creates a `meta[name="theme-color"]` element. A regression verifies that an initially missing element stays absent until the website adds one, and that the website’s late addition remains after disable. The renderer does create a separate instance marker and the collision case verifies that disable removes the renderer’s marker while retaining the site’s own element.

## 3. Safari and CSP

The owner authorized the exact patched bundle. Safari accepted the host-generated package identified in section 1 through Add Temporary Extension and reloaded the enabled extension. Safari showed the existing localhost grant. The unsigned-extension preference was already enabled. The previous Safari observations apply to the original artifact. They showed initial visual darkening under unchanged CSP, a blocked inline proxy, destructive disable, and synthetic popup bypass. The revised strict fixture separates a newly loaded same-origin stylesheet, an in-place CSSOM change, and a rule insertion. A prior jsdom test with the proxy absent retained the old override after the in-place edit and refreshed both overrides after an insertion. The live Safari measurements for the patched artifact are below.

### Patched strict-CSP fixture baseline

Safari reloaded `http://localhost:4173/fixture-csp.html` in the Safari Receiver Isolation Lab d6c9125 repeat profile before any activation. The server returned HTTP 200 for the fixture and late stylesheet. The fixture’s HTTP policy still restricted scripts to the same origin.

The page was light. Web Inspector returned a white card with `rgb(24, 24, 24)` text, a marker background of `rgb(232, 243, 255)`, and an existing CSSOM sample background of `rgb(244, 244, 244)`. The insertion sample had a transparent background and the authored CSSOM sheet had one rule. The latest stylesheet was absent.

The site stylesheet was `style#site-owned-lookalike.darkreader`. Its `.site-owned-marker` rule declared background `#e8f3ff`, text `#103b5c`, and padding `8px`. The site metadata was `meta#site-owned-darkreader-meta[name="darkreader"]` with content `site-authored-sentinel`. Web Inspector held references to both original elements for comparison after activation. The page had no renderer mode, the theme color was `#f4f4f4`, the input read `Original value`, and document focus was on the body.

### Patched strict-CSP fixture while enabled

The owner manually clicked **Enable dark mode**. The popup reported `Dark Reader is enabled`. Safari computed both the root and card backgrounds as `rgb(24, 26, 27)` and the card text as `rgb(232, 230, 227)`. The page reported renderer mode `dynamic`. Both original collision nodes retained their identities and contents. The theme color was `#1e2122`. Safari reported that it refused to execute an inline script under `script-src`, consistent with the renderer’s inline proxy being blocked.

| Fixture action | Authored change | Safari computed result |
| --- | --- | --- |
| Update website state | The late stylesheet loaded with two rules. Its marker background is `rgb(223, 246, 229)` and its input focus outline is `rgb(20, 83, 45)`. | The marker changed from `rgb(30, 33, 34)` to `rgb(17, 59, 35)` while the card stayed dark. |
| Change existing CSS rule | The single CSSOM rule changed from `rgb(244, 244, 244)` to `rgb(245, 166, 35)`. | The sample stayed at its old dark background of `rgb(30, 33, 34)`. The value-only edit did not refresh the override. |
| Insert CSS rule | The second rule set the insertion sample to `rgb(213, 234, 255)`. | The first sample changed to `rgb(181, 116, 8)` and the insertion sample darkened to `rgb(36, 39, 40)`. The insertion refreshed both overrides. |

After the website updates, both original collision nodes were still present by identity. The site's original marker rule still had its original background, the site metadata held `site-authored-updated`, the theme color was `#ffd8a8`, and the new paragraph was present.

### Patched strict-CSP fixture after disable

The owner entered `Distinctive value`, focused the input, and manually clicked **Disable dark mode**. After the page settled, the popup reported `Dark Reader is disabled`. The root returned to `rgb(244, 244, 244)` and the card to white with `rgb(24, 24, 24)` text. Both original collision nodes survived by identity. The page had exactly one `style.darkreader` and one `meta[name="darkreader"]`, the two authored nodes. The renderer mode and scheme attributes were absent.

The site retained the updated `theme-color` (`#ffd8a8`), updated metadata (`site-authored-updated`), and the added paragraph. Both rules in the latest stylesheet remained readable. The marker showed their authored background `rgb(223, 246, 229)`. The CSSOM samples showed the authored values `rgb(245, 166, 35)` and `rgb(213, 234, 255)`. The input kept `Distinctive value`. The fixture and `document.activeElement` both identified `site-input`, even though the toolbar or Web Inspector held Safari’s UI focus during inspection. This records in-page focus after the toolbar action. The authored focus rule remained in the sheet, but its computed outline color while Web Inspector held focus was black.

### Patched explicit preview in Safari

With synthetic permission granted, access valid, Pause Everywhere off, saved preference Off, and native dark on, the explicit preview set the root and card to `rgb(42, 44, 53)`. The compatibility mark’s computed filter was `invert(1) hue-rotate(180deg) brightness(0.76) contrast(0.74) sepia(0.04)`. This confirms that Safari applied the bundled rule to the intended element. Its computed background before filtering was `rgb(44, 48, 56)`.

Three fresh loads changed permission, access, and Pause Everywhere separately while keeping saved preference On and native dark off. Each reported that an eligibility gate blocked preview, kept the white card and original lavender mark, and had `filter: none` and no renderer mode. Safari’s real localhost grant remained enabled.

### Manual Pause Everywhere popup control

**PASS.** The owner reported that, after attempting to enable dark mode through the Safari toolbar popup on the `pauseEverywhere=on` fixture, the page stayed light and **Enable dark mode** was disabled. The popup said “Open the local fixture to use this probe.” The fixture still said “Synthetic preview blocked by an eligibility gate.” The owner’s screenshot report also noted no active renderer mode and no compatibility filter in the console.

The earlier activation bypass did not reproduce through the toolbar. A directly submitted enable command was outside this Safari control. The local bridge tests separately exercise that command with synthetic inputs. The remaining rendering failure observed in Safari is the stale color after an in-place CSSOM edit under strict CSP. Section 4 gives the review dispositions at that checkpoint.

## 4. Review and source access

Local Cubic returned no findings and reported that repository context was unavailable. A separate read-only Codex CLI execution completed its review of all 39 untracked paths and the eight generated package files. It inspected every source and bundle patch hunk, verified the file and tree hashes, checked the bundle patch in both directions, and compared the seven copied package files byte for byte. The reviewer relied on the earlier full review of the pristine renderer and on the reported test runs. It did not exercise Safari or modify the candidate.

| Finding | Disposition at this checkpoint |
| --- | --- |
| P2. Detached style container in the upstream away-injection mode | Reproduced locally on the installed bundle’s bytes using a synthetic DOM with a hostname that selects this mode. After the renderer’s container was removed, a newly added authored stylesheet gained an override inside the detached container and the renderer reported a null stylesheet. The localhost fixture used the other injection mode. A bounded correction and delta review were pending for this package. |
| P2. Inline cleanup keeps detached elements reachable | The strong cleanup map retains element keys until disable. In a local forced-GC check, all 40 removed inline-styled elements remained reachable while the renderer was active and none remained after disable. This measures reachability in the test, not Safari memory use. The patch introduced the strong map. The review called for restoring elements still held by the site without retaining otherwise unreachable elements. |
| P2. WordPress observer survives disable | Reproduced locally. Re-adding the authored class and attribute after disable caused the inherited observer to remove both. This path requires the WordPress marker and is separate from the localhost ownership fixtures. The review called for an explicit scope decision before broader qualification. |
| P2. Strict-CSP CSSOM behavior | Reproduced in Safari. The late stylesheet was loaded and darkened under the unchanged policy. An edit that preserved the rule count left a stale override until a rule insertion triggered a refresh. The review left any proxy or fallback change for a separate decision. |
| P3. Popup denial message | Confirmed in the manual control. The page stayed light and the popup disabled Enable, but its message told the owner to open the fixture they were already using. |
| P3. Regression assertions | The metadata replacement test checks content and can also assert identity. The preview test verifies its synthetic URL setting. It exercises neither a preference store nor production preference resolution. |

A scratch source patch restored the owned container and its style rules when detached. It also restored renderer writes on detached elements and released processed attribute mutation records. Both focused checks passed in jsdom and the existing 46 tests passed with the scratch renderer. These scratch changes had yet to be integrated, packaged, independently reviewed or installed in Safari. Later records cover the Stage A ownership and popup corrections, the Stage B fixture-specific CSSOM helper and the Stage C WordPress change. [Stage A](restoration-followup.md) · [Stage B](cssom-qualification.md) · [Stage C](native-dark-qualification.md)

GPT Repo MCP initially exposed the primary checkout only. The offline CLI registered the exact task root as read-only under `issue-4-rendering-feasibility` in `/Users/daniel/Projects/gpt-repo-mcp-2/config.local.json`. Offline validation passed for all 34 entries and preserved unrelated settings, ownership, and permissions. After the owner restarted the service, the live root list returned all 34 entries, including the original probe worktree. MCP Git status returned the expected branch, HEAD, and 39 untracked paths. Direct reads through that root returned the bridge, preview entry, manifest, build adapter, source patch, and both regression files without truncation or skips. The MCP source patch digest matched the candidate table above.

Issue #4 was open at this checkpoint. The [final feasibility summary](final-feasibility-summary.md) records the later decision and outstanding product work.
