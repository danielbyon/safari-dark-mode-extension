# Popup framework evaluation

This experiment compares React, Preact, and Svelte in isolated Safari toolbar popups. A plain HTML popup provides an unreset reference control set. Each page uses the same fixture, labels, control order, layout, preview, and asynchronous states.

Native macOS Safari appearance and behavior are required selection evidence. No framework can be selected until all four popups have been observed in a real Safari toolbar popup.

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

The toolbar popup, theme/accent appearance, native focus behavior, accessibility tree, and actual offline/CSP startup remain unqualified. If an approved isolated Safari session becomes available, follow the fixed 20-open sequence and record each popup's `data-evaluation-ready-at-ms` value in `evidence/startup-times-template.csv`. Copy the template to `evidence/startup-times.csv`, fill in the values from Safari Web Inspector, then run:

```sh
npm run summarize:startups -- evidence/startup-times.csv
```

The summarizer checks the order and five samples per candidate, then reports median, minimum, maximum, and range. These measurements are page-load-to-controls-ready values from `performance.now()`, not end-to-end timings from opening the toolbar button.

## Decision and evidence

The current decision is no selection. See [the decision record](docs/decision.md), [local qualification](evidence/local-qualification.md), and [the static platform-floor inventory](evidence/dependency-floor.md). Safari 27.2 installation on this Mac does not prove the oldest supported Safari or OS runtime.
