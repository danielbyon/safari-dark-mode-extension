# Website renderer probe

This isolated Manifest V3 extension checks whether Dark Reader 4.9.135 can render and restore a small local page in Safari. The probe covers local rendering, restoration, and synthetic preview eligibility. It does not select a production renderer or implement the product's entitlement, preferences, preview, or pause flows.

## Extension boundary

The main content script runs on `http://localhost/fixture.html` and `http://localhost/fixture-csp.html`. A separate entry loads the synthetic preview fixture only on `http://localhost/preview-fixture.html`. The only declared host permission is `http://localhost/*`; the control page uses `127.0.0.1`, which is absent from the manifest. Safari's WebKit match-pattern implementation rejects port literals and compares a URL's host without its port, so this permission covers `localhost` on any port. The probe server listens only on IPv4 and IPv6 loopback. It uses port 4173 by default; tests request an ephemeral loopback port. See [WebKit's pattern parser](https://github.com/WebKit/WebKit/blob/main/Source/WebCore/page/UserContentURLPattern.cpp#L65-L83) and [URL host matching](https://github.com/WebKit/WebKit/blob/main/Source/WebCore/page/UserContentURLPattern.h#L59-L79). The message bridge loads before the bundled renderer and replies through the synchronous WebExtension `sendResponse` callback described in [the API reference](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/API/runtime/onMessage). The popup sends commands with `browser.tabs.sendMessage` and does not use a background script, `activeTab`, or `runtime.sendMessage`.

The basic fixture loads one same-origin stylesheet. The packaged extension does not call `DarkReader.setFetchMethod` or add a privileged resource loader. The separate comparison harness can record calls to the API's fetch hook.

## Local checks

From this directory, install the pinned development tools and run the package checks:

```sh
npm ci
npm run check
npm run test:coverage
```

`npm run check` runs ESLint, TypeScript's JavaScript checks, deterministic Node tests, and the static extension build. The build verifies the audited upstream hash and the patched output hash before replacing `dist/`. The renderer restoration tests run the actual UMD API in jsdom. Safari supplies the evidence for computed appearance, content security policy, and toolbar behavior.

## Local pages

Start the loopback-only fixture server with `npm run serve`. It serves:

- Fixture: `http://localhost:4173/fixture.html`
- Negative control: `http://127.0.0.1:4173/control.html`

Both pages use the same light surface, dark text, and same-origin stylesheet. The extension matches only the fixture URL path and declares no permission for the control host. The live check records Safari's displayed localhost permission and verifies that the separate control host remains inaccessible.

## Additional fixture controls

The strict fixture at `http://localhost:4173/fixture-csp.html` allows same-origin scripts and inline styles. Safari can block Dark Reader’s inline proxy while still applying its styles. The fixture includes site-owned stylesheet and metadata nodes that share the renderer’s marker names.

The CSSOM experiment adds a declarative page-world script on this fixture alone. It watches four calls on the fixture’s `#site-cssom` sheet: `setProperty`, `removeProperty`, `insertRule`, and `deleteRule`. The isolated content script ignores event data, subscribes during rendering, and looks up the same sheet itself. The renderer refreshes an existing override sheet at most once per animation frame, using the inspected live rules. It accepts up to 32 flat rules using `color` and `background-color`, and limits their serialized text to 4,096 UTF-16 code units including separators. Disable cancels pending work, removes the change listener, and restores wrapped methods whose descriptors the website has left in place. The page can forge the helper’s start and stop signals. This affects the page’s own wrappers. Rendering state and permission checks stay in the isolated script.

1. On a fresh page, record its light colors, the colliding node identities and contents, and the initial `theme-color`. Enable dark mode from the Safari toolbar and record the same values and any CSP error.
2. Click **Update website state**. Confirm that `fixture-latest.css` loaded and inspect the marker before continuing. Note its authored rule and computed color.
3. Click **Change existing CSS rule** and record the computed background on the first CSSOM sample before clicking **Insert CSS rule**. Record both samples after insertion. The first operation changes a declaration without changing the rule count. The second changes the rule count and may trigger the renderer to pick up the earlier change.
4. Edit and focus the input, then disable dark mode from the toolbar. After the page settles, check the latest stylesheet and both CSSOM samples, the metadata and node identities, the added paragraph, the input value, and in-page focus.

For the synthetic fixture at `http://localhost:4173/preview-fixture.html`, start with `?syntheticPreview=1&permission=granted&access=valid&pauseEverywhere=off&savedPreference=off&nativeDark=on`. An eligible explicit preview applies a selected palette and the bundled invert fix to the marked element. Change one gate at a time and check both the automatic preview and manual Enable. A popup activation is ordinary and additionally requires `savedPreference=on&nativeDark=off`. These query values apply only to this fixture. Safari’s host grant governs whether the content scripts can run.

## Safari checkpoint

The generated extension folder is `dist/`. A Safari run must use the shipping macOS Safari build and record the Safari version, macOS version, extension build, fixture URL, and website permission state. Record owner approval for the tested package and any Safari setting or host grant that needs to change.

For each of three fresh fixture loads, capture the extension-off page, enable Dark Reader from the toolbar, confirm the page visibly changes, use the toolbar again after the renderer initializes, disable Dark Reader, and confirm the page returns to its off appearance. Open the negative-control URL and confirm the toolbar does not enable rendering or grant access. Record screenshots or equivalent observations for each state. A passing build or mocked message test does not establish rendering or restoration.

Apple documents that Safari removes a temporary extension when Safari quits or after 24 hours. Record the install and removal times if a temporary extension is loaded: [Running your Safari web extension](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension).

## Renderer provenance

The vendored bundle is `darkreader@4.9.135`, from upstream commit `16315ce11428af9350d8924cea09c4066725709d`. Its npm tarball integrity is `sha512-h/gmS/KzY8HgmsgOSFh7ssJnsC5ymuhIwZqxksPKCS1K400OUJyjDPZN1L2YIrzX+oezhVUNnCDZPfmPUvdJNA==`. The unchanged UMD file has SHA-256 `6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937`. The package's MIT notice is included at `vendor/DARK_READER_LICENSE.txt`. The build applies the LF patches in order and verifies the CRLF byte digest at each step. The restoration digest is `3a1fbacacf96e4b1efef61c888a8d8975f2d837ae9a7032545e419da60806204`. The CSSOM experiment digest is `cb973311f6a8e6d18a5b47894f451b09f8dd84bfb3401f3ec05ef2dadafaf673`. The final digest with the native-dark correction is `8aa65305c4622f401acb60d3d42228f6659eb66e570e5997ead233d58a930906`. The extension packages that verified bundle and the MIT notice.

To regenerate the artifact, check out the upstream commit in a scratch directory, install its locked build dependencies with `npm ci --ignore-scripts`, and run `npm run api` with Node 26. Verify that the build yields the upstream hash. Apply `rendering-restoration.source.patch` with `git apply`, rebuild and verify its hash, then repeat for `cssom-probe.source.patch` and `native-dark.source.patch` in that order. Compare the final `darkreader.js` byte for byte against the extension build. Check the CLI output for its success line, since it can exit zero after logging a build error. To regenerate a bundle patch, normalize the before and after UMD files for that step to LF and create a unified diff with the paths `a/darkreader.js` and `b/darkreader.js`.

The patch keeps references to the static, per-sheet, and shadow styles the renderer creates. It replaces marker-based adoption and cleanup, including cross-instance takeover based on a page’s metadata. Existing lock handling still reads the lock marker. Theme color writes are tracked per element, and their observer distinguishes page writes even when they match the renderer’s last value. This API build modifies existing theme color elements and can wait for a site to add one. It does not create a theme color element. Teardown also restores the renderer’s contributions to inline declarations and stops pending shadow recovery, stylesheet work, and inline updates.

A Dark Reader upgrade requires checking these source hunks against the new ownership and metadata paths, rebuilding both artifacts, and repeating the restoration suite and affected Safari controls. Keep the source and generated bundle patches with their regression evidence.

## Native-dark fixture

Add `?nativeFixture=on` or `?nativeFixture=off` to `/fixture.html` to start with the website's synthetic WordPress dark theme on or off. The site button changes the WordPress class and attribute. The status line reports those markers, conflict events, and calls to the simulated plugin’s `deactivate()` method. Use the toolbar to compare those results before, during, and after ordinary rendering.

On `/preview-fixture.html`, add `nativeFixture=on` alongside the existing synthetic eligibility parameters. With `nativeDark=on`, ordinary popup activation respects native appearance. An eligible explicit preview can temporarily overlap the site theme. The API adaptation leaves the site markers and plugin state available throughout. It keeps the existing upstream extension entry point's conflict handling.

## Rendering comparison fixtures

Serve this tree on port 4174 with `WEBSITE_RENDERER_FIXTURE_PORT=4174 npm run serve`. Keep the original fixture server on port 4173 for the alternate-origin control. All pages use localhost, and the two ports share the Safari host grant.

- `/fixture.html?comparison=1` provides fixed swatches, form states, media, charts and the dynamic action. Add `native=dark` for an initially dark page or `delay=1` for a pending stylesheet during disable.
- `/fixture.html?comparison=frames` provides a same-origin and alternate-port frame, a nested frame, a readable same-origin import, an unreadable alternate-port sheet and a missing resource. The separate redirect and CORS controls stay on the two fixture ports.

The optional `scripts/measure-comparison.mjs` and `scripts/measure-comparison-cost.mjs` run on macOS with a separate Playwright WebKit installation. The installed Safari extension uses its ordinary toolbar path. Reproduction commands and the scope of each instrument are in the [comparison record](../../docs/evidence/rendering-feasibility/comparison-qualification.md).
