# Issue #4 integration and safety follow-up

> This report contains several dated checkpoints. Sections 1–5 describe the interim candidate and review state; the later Safari pass and current comparison disposition are recorded in sections 6–8 and the [final feasibility summary](final-feasibility-summary.md). Earlier statements about uninstalled packages, no commit, and no issue update describe their checkpoint only. The clipboard incident remains recorded without clipboard contents.

## 1. Candidate and preserved evidence

1. Worktree: `/Users/daniel/.codex/worktrees/issue-4-rendering-feasibility/safari-dark-mode-extension`.
2. Branch and base candidate: `codex/issue-4-rendering-feasibility`, commit `55a66648b0777bf2459c7f9c3b65bae1478410ab`.
3. Policy pin: `2026.11.27`, revision `a536fa90a473c346ac5df8b12125a6d2e877ee78`. The pinned [PROCESS.md](https://github.com/danielbyon/development-process/blob/a536fa90a473c346ac5df8b12125a6d2e877ee78/docs/PROCESS.md) was opened directly. Section 6 requires cumulative independent review of the final candidate and correction deltas by a non-authoring reviewer.
4. Dark Reader remains `4.9.135`, upstream commit `16315ce11428af9350d8924cea09c4066725709d`, npm integrity `sha512-h/gmS/KzY8HgmsgOSFh7ssJnsC5ymuhIwZqxksPKCS1K400OUJyjDPZN1L2YIrzX+oezhVUNnCDZPfmPUvdJNA==`. The source and generated UMD hashes are both `6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937`.
5. The package lock hash is `05c2d862dc6859deece185c9cda7d5da2154943cac10e4ff8cbfcccfcd70047f`. The popup and message bridge source hashes are `ce6bf02975dda1db7c661099338da9907db47e8aede77ec02f36f7ceffb35e12` and `3a77fe113433223bf30ee832c01802afacff641206e3bc2e510e9aae0afb3297`.
6. The extension manifest hash is `7671dcfc6efe5dd74dff7d721c2989df7554be788f17892c9f1e72b2a1b81018`. The test-only preview script hash is `20b1b2acc0458c3a381f27f4487ce20c83c976847d5b612272ceb178172be8c2`; the fixture server hash is `f50704a07ca6d42eb0af0fe5c2f67c552d8d96b4de99501daa6d379e13ffc0ce`.
7. The loadable `Probes/WebsiteRenderer/dist/` bundle tree digest is `f0ddd18948078e856ee1eca48dffbc9ecf052c2c2768f8b2381779cf390093ca`. It contains eight files; each matches its build input, including the unchanged renderer. The source tree digest, excluding generated `dist/` and `node_modules/`, is `081ad46b39eef9d3406ddd8c3da0e2ed6bb66cb71ecbc44e6e6fdf90fbcc1467`.
8. The original Safari record in `initial-checkpoint.md` remains unchanged. Its three manual enable/disable cycles apply to `/fixture.html`; the earlier accessibility-driven failure remains separate, with cause unknown.
9. No tracked files are modified. The probe and evidence directories remain untracked. No vendored renderer source was changed.

## 2. Local integration checks

1. `npm run check` passed before Safari qualification: ESLint, TypeScript checks, 29 Node tests, and the static extension build.
2. `npm run serve` is running for the manual checks at `http://localhost:4173`. `lsof` confirmed listeners on `127.0.0.1:4173` and `[::1]:4173`, with no non-loopback listener.
3. Safari received the temporary extension from the exact `Probes/WebsiteRenderer/dist/` directory. The Developer setting “Allow unsigned extensions” was already on and was left unchanged. Safari shows the extension active in the fixture profile. Its manifest grants `http://localhost/*`; content scripts match only `/fixture.html`, `/fixture-csp.html`, and `/preview-fixture.html`.
4. Safari describes the grant as access to read and alter localhost webpage content and view localhost browsing history. The owner confirmed installation and separately confirmed this access grant for the fixture checks.
5. The strict-CSP response remains `default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self'; base-uri 'none'; form-action 'self'`. The header was verified from the running loopback server and has not been weakened.
6. The original fixture keeps its direct popup-to-content-script message path. The preview fixture has a separate exact path match and adds no background relay.
7. Message tests cover responses before renderer initialization, after initialization, and after repeated enable/disable calls. The popup test confirms a second click is ignored while the first tab message is pending.
8. Synthetic preview tests use a fake renderer. They cover an eligible explicit preview and independent permission denial, invalid access, Pause Everywhere, and no-preview controls. They verify the `invert` fix and appearance passed to the API. The test supplies a frozen preference object and checks that it remains unchanged, but the fixture does not read or write that object. The adapter also does not read the `savedPreference` or `nativeDark` query values. These checks do not implement preference resolution or native-scheme simulation, and they do not prove Dark Reader’s visual effect in Safari.

## 3. Source-level renderer and integration findings

1. Dark Reader 4.9.135 creates an inline `<script>` marked `.darkreader.darkreader--proxy` with `createOrUpdateScript()` (`vendor/darkreader.js:8298–8305`), inserts it into `document.head`, and removes it immediately (`vendor/darkreader.js:8598–8609`). The inserted script calls `injectProxy()` in the page world. Safari recorded a Content Security Policy rejection for this inline script on the strict-CSP fixture. Initial visual darkening still succeeded; the blocked proxy’s effect on dynamic stylesheet handling remains unqualified.
2. The public `disable()` calls `removeDynamicTheme()` (`vendor/darkreader.js:9588–9591`). That cleanup removes `meta[name="darkreader"]` and then every document element with class `.darkreader` (`vendor/darkreader.js:9255–9291`). Those broad selectors match the fixture’s site-owned metadata and stylesheet. Safari confirmed both existed before enable and after enable, then were absent after disable.
3. Dark Reader caches the first `theme-color` content in `srcMetaThemeColor` and unconditionally restores that value at cleanup (`vendor/darkreader.js:6629–6675`). Safari confirmed that a site update from `#f4f4f4` to `#ffd8a8` while enabled was overwritten with `#f4f4f4` on disable.
4. A separate source review found that the popup sends `set-enabled` through `scripts/message-bridge.js`, whose handler calls `DarkReader.enable()` without checking synthetic preview gates. `scripts/preview-eligibility-fixture.js` checks permission, access, and Pause Everywhere before its own automatic enable. The isolated eligibility tests do not exercise the popup-to-bridge path. Safari has not tested a denied preview through that popup path.

## 4. Safari observations

### Point 1: before enabling

Safari loaded `http://localhost:4173/fixture-csp.html` in the “Safari Receiver Isolation Lab d6c9125 repeat” profile. The page was light, and no enable action had occurred.

1. `theme-color` was `#f4f4f4`.
2. The site-owned `style#site-owned-lookalike.darkreader` existed. Its text defined `.site-owned-marker` with background `#e8f3ff`, color `#103b5c`, and padding `8px`.
3. The site-owned `meta#site-owned-darkreader-meta[name="darkreader"]` had content `site-authored-sentinel`.
4. The site stylesheet `/fixture.css` was active. The page reported the site-owned marker present and the latest update missing.
5. No dynamic content was present. The input value was `Original value`; the fixture reported focus on `body`.
6. The Safari popup reported `Dark Reader is disabled` and showed `Enable dark mode`. The direct popup-to-content-script request returned the off state after content scripts loaded. Safari’s transient pre-bundle interval was not observed.
7. Safari Web Inspector was opened for read-only inspection. Its Console was later used to record computed style and CSP/resource errors.

### Point 2: immediately after enabling

The owner manually clicked `Enable dark mode`. The popup reported `Dark Reader enabled` and changed to `Disable dark mode`.

1. The page visibly darkened. A read-only Console evaluation returned body and card backgrounds `rgb(24, 26, 27)` and card text `rgb(232, 230, 227)`.
2. `theme-color` was `#1e2122`. The original site-owned metadata sentinel and lookalike style were still present; the marker remained light with computed background `rgb(232, 243, 255)`.
3. `/fixture.css` was active, the latest stylesheet was absent, no dynamic content had been added, the input remained `Original value`, and the fixture reported focus on `body`.
4. Safari’s Console reported: “Refused to execute a script because its hash, its nonce, or 'unsafe-inline' does not appear in the script-src directive of the Content Security Policy,” sourced to `fixture-csp.html:0`. This confirms the inline proxy was blocked; it did not prevent initial darkening.

### Point 3: after the site update while enabled

The owner clicked `Update website state` and changed the input to `Distinctive value`.

1. The page remained visibly dark. The fixture reported `theme-color` `#ffd8a8`, metadata `site-authored-updated`, the site-owned marker present, the latest stylesheet link present, and a paragraph added by the website.
2. The site-owned lookalike style and updated metadata were still present. The input value was `Distinctive value`; the fixture’s focus readout was `body` at this observation. The update handler did not change the lookalike style’s CSS text; it added a link and updated the metadata and page content.
3. `fixtures/fixture-latest.css` defines a green site marker (`#dff6e5`, `#123e24`) and a green focus outline (`#14532d`). The fixture server was initially unavailable and Safari logged two failed requests. After the server restarted, the stylesheet URL returned HTTP 200, establishing transport only. The stylesheet's application during the Safari run and its preservation after disable remain unverified.

### Point 4: after disable and settling

The owner focused the input before using Safari's toolbar popup, manually clicked `Disable dark mode`, and waited five seconds. The popup reported `Dark Reader disabled` and showed `Enable dark mode`.

1. The page visibly returned to its light appearance, and `theme-color` read `#f4f4f4` rather than the site’s latest `#ffd8a8` value.
2. The updated metadata was missing, and the site-owned marker was missing. Both elements had been present at Points 1–3. This reproduces renderer cleanup deleting website-owned elements that share Dark Reader’s marker names.
3. The dynamic paragraph and input value `Distinctive value` remained. The fixture reported focus on `site-input` after disable. Because the owner deliberately focused the input before the toolbar interaction, this observation shows it remained focused afterward; it does not isolate a renderer-caused focus change.
4. The latest stylesheet link remained in the page. Its URL later returned HTTP 200 after the server restarted, but Safari did not verify the external rules' application or preservation through disable.

### Preview controls

Safari loaded the eligible fixture with `permission=granted`, `access=valid`, `pauseEverywhere=off`, `savedPreference=off`, and `nativeDark=on`. The page reported that preview enabled with its bundled compatibility fix. The page darkened, and the compatibility mark stayed pale lavender with a readable label. This is a visual observation of the configured `invert` fix. Computed colors were not captured on the eligible page. The `savedPreference` and `nativeDark` query values are not consumed by the adapter; the explanatory text on the page is static.

For permission denial, Safari loaded the same page with `permission=denied`. The page reported that an eligibility gate blocked preview. The page and card stayed light, and the Console returned the original mark colors: background `rgb(242, 233, 255)` and text `rgb(59, 40, 82)`.

For invalid access and Pause Everywhere, Safari loaded separate pages with `access=invalid` and `pauseEverywhere=on`, respectively. Both reported that an eligibility gate blocked preview. Each returned root background `rgb(244, 244, 244)`, card background `rgb(255, 255, 255)`, mark background `rgb(242, 233, 255)`, mark text `rgb(59, 40, 82)`, and mark filter `none`. These results confirm all three synthetic fixture gates block the automatic preview path. Safari’s actual localhost host grant remained enabled during all cases, so the permission case does not establish behavior after a real Safari permission denial.

The first computed-style expression stayed in the Console prompt until a later Return keypress executed it. Safari briefly switched to an unrelated Personal profile window during inspection; no actions were taken there.

### Manual popup route while a synthetic gate is active

On the `pauseEverywhere=on` preview page, the owner manually opened the extension popup and clicked Enable. The page darkened while its fixture status continued to say the synthetic eligibility gate blocked automatic preview. The owner then manually clicked Disable and reported that the original appearance returned. Afterward, Web Inspector showed the original root and card colors, original compatibility-mark colors, and `filter: none`; the popup reported Dark Reader disabled. Safari's real localhost host grant remained enabled. This confirms that the popup route bypasses this fixture's synthetic Pause Everywhere gate; it does not establish behavior under actual Safari permission denial or a production Pause Everywhere setting.

## 5. Independent review and remaining limits

1. An earlier separate non-authoring Codex review covered all 34 untracked paths, all eight ignored generated `dist/` files, the complete vendored renderer, the lockfile, and renderer hashes. It made no edits, but predates the Safari preview observations recorded above.
2. A second separate non-authoring Codex review inspected all 34 current untracked paths, all eight ignored `dist/` files, the final evidence report, and the relevant popup, eligibility, cleanup, and `theme-color` source. It verified the current candidate identity and Dark Reader source/dist hashes; each generated `dist/` file matched its build input. It reconfirmed the site-owned DOM cleanup defect, stale `theme-color` restoration, popup bypass of the synthetic Pause Everywhere gate, and that the preference immutability assertion does not exercise adapter behavior. It did not reread the entire vendored renderer or inspect ignored `.codegraph/`, `.tokensave/`, and `node_modules/` state. Taken together, the two reviews cover the unchanged full renderer and the final untracked candidate and Safari evidence; there is no implementation correction delta because no code was changed. No screenshot files were present in the candidate inventory.
3. The smallest correction to consider after owner approval is to track renderer-created DOM nodes by identity and remove only those nodes. Generic `.darkreader` classes and `meta[name="darkreader"]` do not establish ownership. Theme-color cleanup should restore the cached value only while the current value still matches Dark Reader’s last write. Both changes are at the vendored renderer boundary.
4. No implementation correction, engine adaptation, production entitlement verification, saved-preference resolution, preview lifecycle, commit, or issue update has been made. The vendored renderer remains unchanged. Issue #4 remains open.
