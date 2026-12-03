# Issue #4 initial rendering checkpoint

## Result

Manual Safari interaction passed on the pinned fixture. The owner reported successful enable and disable actions on all three fresh fixture loads. After the first cycle, the page was also observed in its original light appearance: a light background, dark text, and a white content card.

The `127.0.0.1` control page stayed light. Its extension popup said, "Open the local fixture to use this probe," and the Enable button was disabled. The manifest grants access to `localhost` and excludes `127.0.0.1`.

The November 30 checkpoint passed on this Safari fixture. Broader site qualification was outside that run.

Two accessibility-driven observations are recorded separately. An earlier activation closed the popup, left the page light, and produced no recorded `set-enabled` response; its cause was not established. A later accessibility automation attempt timed out without toggling the control. Neither observation is counted as a manual cycle or used to explain the manual results.

## Candidate identity

- Policy pin: `2026.11.27`, revision `a536fa90a473c346ac5df8b12125a6d2e877ee78`
- Renderer: Dark Reader `4.9.135`
- Upstream commit: `16315ce11428af9350d8924cea09c4066725709d`
- npm tarball: `darkreader-4.9.135.tgz` (identified by the [archived package provenance](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#renderer-provenance))
- npm integrity: `sha512-h/gmS/KzY8HgmsgOSFh7ssJnsC5ymuhIwZqxksPKCS1K400OUJyjDPZN1L2YIrzX+oezhVUNnCDZPfmPUvdJNA==`
- Vendored UMD SHA-256: `6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937` ([archived pristine UMD](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/darkreader.js))
- License: MIT, copied from the pinned npm package. [Archived MIT notice](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/DARK_READER_LICENSE.txt)

The initial manifest granted `http://localhost/*` and injected the message bridge before the bundled renderer on `http://localhost/fixture*`. The negative-control page uses `127.0.0.1`, which is not included in the manifest. The fixture used same-origin CSS, and first-party code did not configure a resource fetch method. [Recorded initial manifest scope](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/initial-checkpoint.md#candidate-identity) · [Archived fixture routes](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#local-pages)

## Local validation

These commands and results belong to the initial probe package. [Archived package check method](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#local-checks)

- Clean install: `npm ci --ignore-scripts` passed; npm reported no vulnerabilities.
- Package check: `npm run check` passed ESLint, TypeScript checks, all 20 Node tests, and the static extension build after temporary diagnostics were removed.
- Local review: `cubic review` completed with no issues found.
- Coverage: 98.95% line coverage, 98.18% branch coverage, and 100% function coverage across instrumented files. The bridge is 100% for all three measures; the popup is 97.87% line, 96.30% branch, and 100% function coverage.
- Fixture server: the fixture and control pages and fixture stylesheet returned HTTP 200. The server was stopped after the Safari control.
- Hosted CI was `NOT_RUN` for this checkpoint. The package workflow had been configured and had no run at that point. [Archived workflow](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/.github/workflows/website-renderer-probe.yml)

These checks use Node and mocked extension APIs. They do not establish Safari rendering, permission behavior, or teardown.

## Safari observations

Validation date: 2026-11-30. Safari 27.2 ran on macOS 27.2.1. The temporary extension was `Website Renderer Feasibility Probe 0.1.0`. While it was installed, Safari site access was limited to `localhost`; Private Browsing was off, and Share across devices was on. The extension was removed after the control, and Safari's Allow unsigned extensions setting was turned off.

| Check | Status | Evidence |
| --- | --- | --- |
| Initial state query from the localhost fixture | `PASS` | The bridge returned `{"ok":true,"enabled":false}`. |
| Fresh-page cycle 1 | `PASS` | Owner reported activation and deactivation succeeded. The restored light appearance was also observed. |
| Fresh-page cycle 2 | `PASS` | Owner reported that manual enable and disable actions worked. |
| Fresh-page cycle 3 | `PASS` | Owner reported that manual enable and disable actions worked. |
| Negative control at `http://127.0.0.1:4173/control.html` | `PASS` | The page stayed light. The popup said to open the local fixture, and Enable was disabled. |
| Earlier accessibility-driven activation | `OBSERVED FAILURE; CAUSE UNKNOWN` | Popup closed, page stayed light, and no `set-enabled` response was recorded. This was not a manual interaction. |
| Later accessibility automation attempt | `NOT COUNTED` | The attempt timed out without toggling the control. |
| Browser build, site access, and extension identity | `RECORDED` | Safari 27.2, macOS 27.2.1; localhost-only site access; temporary extension `0.1.0`. |
| Cleanup | `PASS` | Temporary extension removed, unsigned extensions disabled, and fixture server stopped. |

Safari removes temporary extensions on quit or after 24 hours, as described in [Apple's instructions](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension). Issue #4 was open at this checkpoint.
