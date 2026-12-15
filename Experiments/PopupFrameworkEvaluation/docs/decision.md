# Evaluation decision record

## Current decision

No framework is selected. Selection requires matched appearance and behavior evidence from a real macOS Safari toolbar popup, including platform-rendered controls. The popup was not loaded in Safari, so that gate remains open. Only the Owner may reduce the approved evidence requirement.

## Matched comparison

React, Preact, Svelte, and the plain HTML reference implement the same bounded synthetic fixture. The reference is a control baseline, not a fourth framework candidate. Every page includes a native checkbox, theme select, save-scope select, range input, color input, and submit button. The unreset HTML page appears in the same isolated Safari toolbar popup as the framework candidates.

The fixture keeps values in memory. It provides Adaptive, Light, and Dark themes, This website and Default scopes, brightness from 25 to 100, and a link color. The lower bound keeps the sample visible throughout the fixture's range. Editing a control updates the preview before save. A successful mock save updates the visible saved-values summary. This bounded fixture does not define production ranges, persistence, scope inheritance, or product semantics.

Each framework's own component testing library runs the shared eight-case suite. The HTML page uses the same cases through a DOM harness. Tests check initial controls, saved values, preview changes, save-status updates, loading and save states, errors, and document-order keyboard focus. JSDOM results do not prove Safari focus behavior or appearance.

## Native Safari qualification

For each candidate and the HTML reference, record light and dark appearance, system accent color, native control rendering, pointer interaction, focus behavior, accessibility-tree labels and announcements, and the matched async states. Record Safari Advanced “Press Tab to highlight each item” and macOS Keyboard Navigation as found. Do not change shared settings. Apple's webpage keyboard behavior is a confound and does not establish toolbar-popup behavior.

Repeat startup measurements with five fresh popup opens per candidate in this order:

1. React, Preact, Svelte, Reference
2. Preact, Svelte, Reference, React
3. Svelte, Reference, React, Preact
4. Reference, React, Preact, Svelte
5. Reference, Svelte, Preact, React

After each open, record the ready marker's `data-evaluation-ready-at-ms` value from Safari Web Inspector. The checked-in summarizer reports median, minimum, maximum, and range for each candidate. Record actual offline startup and CSP behavior separately. Neither the marker nor a local bundle inspection proves offline behavior.

## Host route and boundary

The task builds a separate macOS Safari extension host project for each popup. Xcode signs each local app with “Sign to Run Locally,” without a development team or provisioning profile. Build and signature verification passed locally. No host app was launched and no extension was loaded.

Apple documents a Safari Developer setting for unsigned extensions. A Safari profile can isolate extension activation, but Safari shares some settings across profiles. The current UI binding failed before that setting or a dedicated evaluation profile could be inspected. The live Safari lane remains stopped. The narrowest continuation is an accessible Safari UI session and a dedicated clean evaluation profile with unsigned-extension loading already permitted. If that setting is off, the Owner must decide whether to enable the shared Safari Developer setting and authorize activating only these four local evaluation apps in that profile. Do not use production signing or provisioning, machine-wide setting changes by the Implementor, personal Safari data, or emulator evidence as a substitute.

## Framework and ecosystem notes

The comparison uses each framework's component-testing adapter and DOM Testing Library. Additional UI libraries were screened but not added because their selection patterns change the native control comparison or need separate compatibility review.

| Framework | Test ecosystem | Component option screened | Evaluation |
| --- | --- | --- | --- |
| React | React Testing Library, DOM Testing Library, user-event | React Aria Components 1.23.0 | Supports the pinned React 19 peer range. Its Select uses a custom listbox and popover. |
| Preact | Preact Testing Library, DOM Testing Library, user-event | Oracle JET Preact components 21.1.0 | Package metadata pins Preact 10.29.1, omits a license field, and reports 64.7 MB unpacked. It needs separate compatibility and license review. |
| Svelte | Svelte Testing Library, DOM Testing Library, user-event | Bits UI 2.24.1 | Supports Svelte 5. Its Select uses a custom popup. |

React Aria Components reports Apache-2.0 licensing and React 19 peer support. Bits UI reports MIT licensing and Svelte 5 peer support. None of the screened component packages is in the candidate graph.

## Build output and alternatives

The Vite builds emit an HTML page, JavaScript, CSS, and a Safari manifest for each candidate. The latest local build produced these sizes:

| Candidate | JavaScript | CSS | JavaScript and CSS, gzip level 9 |
| --- | ---: | ---: | ---: |
| React | 225,150 bytes | 986 bytes | 69,794 bytes |
| Preact | 19,615 bytes | 986 bytes | 8,126 bytes |
| Svelte | 46,123 bytes | 986 bytes | 18,144 bytes |
| HTML reference | 8,702 bytes | 986 bytes | 3,302 bytes |

The gzip column adds separate level 9 gzip sizes for JavaScript and CSS. These are generated build outputs, not Safari runtime measurements. Static target and dependency evidence is separate from runtime evidence in [the platform-floor inventory](../evidence/dependency-floor.md).

The comparison uses platform-rendered native controls where suitable. It omits custom selects and CSS `appearance: base-select`; Safari 27's customizable select treatment would test a different control and does not establish the minimum OS floor. Production popup code, app manifest, Swift persistence, Xcode integration, shared resolver, existing workflows, and #33 files remain outside this task.

## Readiness gates and ownership

Before a draft is published, the local scope, local checks, and independent Standards and Spec review must be complete. The exact candidate must then pass required pull-request CI before readiness. Standards and Spec review has not been obtained in this Implementor session because no authorized independent non-authoring reviewer is available. No PR has been published, so PR-triggered CI is not run.

This record follows the approved Issue #34 plan and amendment. The scoped authorization and assurance are recorded in the [execution exception](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7718815108), [initial qualification contract](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7717061662), and [manual workflow exception](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7719833007).

References: [Apple Safari keyboard behavior](https://support.apple.com/guide/safari/keyboard-shortcuts-and-gestures-cpsh003/mac), [WebKit Safari 27 features](https://webkit.org/blog/18325/webkit-features-for-safari-27-0/), [Apple: Running a Safari web extension](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension), and [Apple: Safari Profiles](https://support.apple.com/en-sg/105100).
