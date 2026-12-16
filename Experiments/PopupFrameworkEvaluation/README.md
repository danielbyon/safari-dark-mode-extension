# Popup framework evaluation

This experiment compares React, Preact, and Svelte in isolated Safari toolbar popups. A plain HTML popup provides an unreset reference control set. Each page uses the same fixture, labels, control order, layout, preview, and asynchronous states.

The Owner selected Preact for #34 (decision receipt `Sentinel_01e08eb7d6dc81918cb3b4cab0fa4f39`). This records the framework choice for the evaluation. It does not waive applicable pre-merge checks or authorize the separate #42 implementation.

## Scope

The experiment uses a synthetic in-memory preference fixture. It offers Adaptive, Light, and Dark themes; This website and Default save scopes; a 25 to 100 brightness slider; and a link-color input. Changes update the sample preview immediately. A successful mock save updates the visible saved-values summary. These values describe only the comparison fixture. They do not establish production preference ranges, persistence, scope inheritance, or product behavior.

All source, extension manifests, build scripts, tests, and evidence belong here. The manifests request no permissions and define no background worker, messaging, production identifier, or connection to production Swift persistence. Generated browser and Xcode build output stays ignored under `dist/` and `host/generated/`.

## Local checks

Use Node 26 or later:

```sh
npm ci
npm run check
```

The check runs type diagnostics, lint, the four matched component suites, and four independent builds. Each suite runs the same eight user-visible cases. DOM tests check semantics, async states, preview and saved values, save-status updates, and document-order focus. They do not establish Safari control styling, Safari keyboard behavior, screen-reader output, offline behavior, or deployment-floor runtime support.

## Safari host build

On a Mac with Xcode command-line tools, build four separate local Safari host projects and ad-hoc signed apps:

```sh
npm run build:safari-hosts
```

The script packages each built extension with `safari-web-extension-packager`, then runs `xcodebuild` with `Sign to Run Locally`, no development team, and no provisioning profile. Each run has a unique folder under `host/generated/runs/`. `current-run.txt` points to the latest run after all four apps and extension signatures verify. A failed run leaves the previous completed run current; earlier generated outputs stay in place. This verifies local packaging, build, and signature integrity. It does not load or run an extension in Safari.

Apple's documented local extension route may require Safari's shared Developer setting, “Allow unsigned extensions.” Safari Profiles separate extension activation and website data, while some Safari settings remain shared. The setting and a dedicated profile were not inspected in the UI during this task. No route was used to bypass that limitation. See [host observations](evidence/host-observation.md).

## Safari measurements

The Owner reports that all four builds looked and behaved alike in a modern Safari guest smoke for appearance, native controls, Tab, Save, and reset. The fixed 20-load WKWebView page comparison recorded these medians and ranges: React 48 ms (48–121), Preact 49 ms (45–54), Svelte 47 ms (44–47), and the HTML reference 42 ms (42–43). It used five loads per build at 336×600 and a document-start observer for `data-evaluation-ready="true"`. The observed timer increment was about 1 ms, so the small differences do not establish a speed winner.

The WebKit comparison measures document-to-controls-ready page time. It does not measure Safari toolbar-open time, first paint, or extension startup. Exact Safari focus behavior, accessibility-tree output, VoiceOver, runtime extension CSP/preload behavior, offline startup, and oldest-platform runtime remain unverified or deferred. The [qualification record](evidence/local-qualification.md) keeps these checks separate.

## Decision and evidence

The Owner's Preact choice does not implement #42 or define the #36/F4 interface. #42 must use the admitted #34/F3 and #36/F4 outputs; #36 remains open and its interface depends on #33. Applicable checks before production merge remain in the [decision record](docs/decision.md) and [qualification record](evidence/local-qualification.md). Oldest-platform runtime checks remain deferred to release; an installed newer Safari does not prove floor support.
