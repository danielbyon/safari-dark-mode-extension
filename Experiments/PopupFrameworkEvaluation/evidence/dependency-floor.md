# Static dependency and platform-floor inventory

This inventory binds source features, locked dependencies, and emitted syntax targets to the requested platform floor. It is static compatibility evidence. Runtime on the oldest supported OS remains unverified.

## Platform mapping

| Requested floor | Safari generation | Evidence |
| --- | --- | --- |
| iOS 17 and iPadOS 17 | Safari 17 | Apple's Safari 17 release notes list iOS 17 and iPadOS 17. |
| macOS 14 | Safari 17 | Safari 17 is listed for macOS Sonoma. |
| Installed host | Safari 27.2 | The local bundle version was read from `/Applications/Safari.app`; this establishes installed-browser availability only. |

Source: [Safari 17 Release Notes](https://developer.apple.com/documentation/safari-release-notes/safari-17-release-notes).

## Emitted target and APIs

The shared Vite configuration explicitly targets `safari17` and `ios17` for JavaScript and CSS in all four builds. This controls syntax output. It does not qualify runtime APIs or the generated macOS app host, whose Xcode deployment target is 27.2.

| Source | Concrete features and APIs | Static compatibility evidence |
| --- | --- | --- |
| `src/shared/fixture.ts` | `URLSearchParams`, promises, `window.setTimeout`, and ordinary JavaScript values | Long-established web APIs supported before the requested Safari 17 floor. |
| Framework components and `src/reference/controls.html` | Checkbox, select, range, color, form, labels, SVG preview, `output`, and ARIA status/error roles | Standard HTML, SVG, and ARIA features; local tests check accessible names and state in JSDOM. |
| `src/shared/popup.css` and page metadata | `color-scheme: light dark` and the color-scheme meta hint | WebKit can render native controls for the selected scheme; the CSS applies no custom control appearance or accent color. |
| `host/manifests/*.json` | Manifest V3 `action.default_popup` | Minimal isolated Safari web-extension manifests with no requested permissions. Safari runtime loading was not tested. |

The experiment does not use `appearance: base-select`, native messaging, production persistence, or browser-specific runtime APIs.

## Locked dependency inventory

Exact resolved versions are in `package-lock.json`. Direct package versions are pinned in `package.json`.

| Candidate | Runtime framework | Build adapter | Component test adapter | Compatibility evidence |
| --- | --- | --- | --- | --- |
| React | `react` and `react-dom` 19.3.1 | `@vitejs/plugin-react` 6.3.1 | `@testing-library/react` 16.3.3 | React's client documentation covers supported browsers; the emitted syntax target is Safari 17 and iOS 17. |
| Preact | `preact` 11.3.0 | `@preact/preset-vite` 2.10.6 | `@testing-library/preact` 3.2.6 | Preact 11 documentation lists Safari 12.1 and later. |
| Svelte | `svelte` 5.61.0 | `@sveltejs/vite-plugin-svelte` 7.3.3 | `@testing-library/svelte` 5.4.2 | SvelteKit's browser guidance describes a Vite Safari 16.4 baseline; this build targets Safari 17 and iOS 17. |
| All candidates | `vite` 8.4.3 | — | Vitest 5.1.2 and JSDOM 31.3.0 | Build and test tooling runs on Node 26 and is absent from extension outputs. |

Sources: [React client browser support](https://react.dev/reference/react-dom/client), [Preact browser support](https://preactjs.com/about/browser-support/), [SvelteKit browser support](https://svelte.dev/docs/kit/faq), and [Vite build compatibility](https://vite.dev/guide/build).

The direct locked packages use MIT, MIT OR Apache-2.0, or Apache-2.0 licensing. Framework test adapters, build plugins, and the test runner are development dependencies and are absent from the Safari output folders.

React Aria Components 1.23.0, Bits UI 2.24.1, and Oracle JET Preact components 21.1.0 were screened as component-library options. React Aria and Bits UI use custom select patterns. Oracle JET Core Pack is Preact-based; its package metadata pins Preact 10.29.1 and reports 64.7 MB unpacked for version 21.1.0. It is absent from the candidate graph and needs separate compatibility and license review.

## Evidence status

| Evidence | Status |
| --- | --- |
| Exact package graph and direct versions | Recorded in the lockfile and package manifest |
| JavaScript/CSS targets | Checked in shared Vite configuration and emitted build |
| Concrete source features and API inventory | Recorded above |
| Runtime on iOS 17 and iPadOS 17 | NOT RUN |
| Runtime on macOS 14 | NOT RUN |
| Safari 27.2 toolbar popup | NOT RUN; installed browser version does not establish this evidence |
