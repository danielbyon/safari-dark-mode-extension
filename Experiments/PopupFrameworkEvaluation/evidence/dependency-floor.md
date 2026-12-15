# Static dependency and platform-floor inventory

This inventory ties source APIs and locked runtime packages to the emitted build target. It summarizes static compatibility evidence; runtime on the oldest supported OS remains unverified.

## Platform mapping

| Requested floor | Safari generation | Evidence |
| --- | --- | --- |
| iOS 17 and iPadOS 17 | Safari 17 | Apple's Safari 17 release notes list iOS 17 and iPadOS 17. |
| macOS 14 | Safari 17 | Apple lists Safari 17 for macOS Sonoma, which is macOS 14. |
| Current host | Safari 27.2 | The installed Safari bundle version was read locally. This qualifies installed-browser availability only. |

Source: [Safari 17 Release Notes](https://developer.apple.com/documentation/safari-release-notes/safari-17-release-notes)

## Emitted target

The shared Vite configuration sets both JavaScript and CSS targets to safari17 and ios17. It applies to the React, Preact, Svelte, and HTML-reference builds. Vite's current default is newer than this declared target; the explicit setting is intentional.

The target controls syntax lowering. The dependency inventory and OS floor still require separate API review and runtime evidence.

## App code and APIs

| Source | Concrete features or APIs | Compatibility evidence |
| --- | --- | --- |
| shared/fixture.ts | URLSearchParams, Promise, window.setTimeout, ordinary DOM values | These are longstanding web-platform APIs. The target browsers are newer than their initial Safari support. |
| reference/controls.html and each framework component | input type checkbox, select, option, button, form submission, labels, status and alert roles | These are standard HTML and ARIA semantics; the test suites check accessible names and state in JSDOM. |
| shared/popup.css and page heads | color-scheme light dark and the color-scheme meta hint | WebKit selects its native light or dark control rendering. The stylesheet applies no control-specific appearance rules. |
| host/manifests/*.json | Manifest V3 action.default_popup | The host manifest is a minimal isolated Safari web extension with no permissions or production identifier. Safari runtime loading is not verified in this session. |

No customizable select treatment, native messaging, production persistence, or browser-specific runtime API is used.

## Locked runtime and tooling inventory

The exact resolved graph is recorded in package-lock.json. Direct versions are pinned in package.json:

| Candidate | Framework | Vite adapter | Component test adapter | Static compatibility evidence |
| --- | --- | --- | --- | --- |
| React | react and react-dom 19.3.1 | @vitejs/plugin-react 6.3.1 | @testing-library/react 16.3.3 | React documents support for popular browsers; the emitted bundle targets Safari 17 and iOS 17. |
| Preact | preact 11.3.0 | @preact/preset-vite 2.10.6 | @testing-library/preact 3.2.6 | Preact's browser-support documentation lists Safari 12.1 and later for Preact 11. |
| Svelte | svelte 5.61.0 | @sveltejs/vite-plugin-svelte 7.3.3 | @testing-library/svelte 5.4.2 | Svelte's browser guidance describes Vite's default Safari 16.4 baseline. This build targets Safari 17 and iOS 17. |
| All | vite 8.4.3 | — | Vitest 5.1.2, JSDOM 31.3.0 | Build and test tooling runs on Node 26. It is not shipped in the Safari extension folders. |

Sources: [React client browser support](https://react.dev/reference/react-dom/client), [Preact browser support](https://preactjs.com/about/browser-support/), [SvelteKit browser support](https://svelte.dev/docs/kit/faq), and [Vite build compatibility](https://vite.dev/guide/build).

The direct locked packages use MIT, MIT OR Apache-2.0, or Apache-2.0 licenses. Exact package versions are in package.json and package-lock.json. The framework-specific test adapters, bundler plugins, and test runner are development dependencies and are absent from the Safari output folders.

React Aria Components 1.23.0, Bits UI 2.24.1, and Oracle JET Preact components 21.1.0 were screened as component-library options. React Aria and Bits UI use custom select patterns. Oracle JET documents its Core Pack as Preact-based; the package metadata pins Preact 10.29.1 and reports 64.7 MB unpacked for version 21.1.0. It is absent from the candidate graph and needs separate compatibility and license review.

## Evidence still required

1. Bind the recorded output sizes and static target review to the final candidate identity in the handoff.
2. Obtain actual runtime evidence on iOS 17, iPadOS 17, and macOS 14, or report the exact missing evidence. Safari 27.2 evidence applies to the installed host and does not establish those deployment floors.
3. Obtain actual macOS Safari toolbar-popup evidence for appearance and interaction before any selection.
