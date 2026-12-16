# Evaluation decision record

## Current decision

The Owner selected Preact for the #34 framework evaluation (receipt `Sentinel_01e08eb7d6dc81918cb3b4cab0fa4f39`). This is the final framework choice for #34. It does not authorize production implementation, publication, or merge, and it does not waive applicable pre-merge checks.

The choice favors Preact's smaller framework output and straightforward glue. The four-build manual Safari report supports smoke-level appearance and control parity. The fixed-viewport WebKit page comparison found no measured speed winner. Exact focus behavior, VoiceOver, controlled browser async failure, extension CSP/preload behavior, offline startup, and oldest-runtime behavior remain unverified or deferred in the [evidence matrix](../evidence/local-qualification.md#selection-evidence-matrix).

The Owner's choice does not waive checks that remain required before production merge. The supported floors remain macOS 14/Safari 17 and iOS/iPadOS 17; runtime checks on those oldest versions remain deferred to release. The full production lifecycle and runtime matrix remains downstream in #12. Only the Owner may reduce the approved evidence requirement.

## Matched comparison

React, Preact, Svelte, and the plain HTML reference implement the same bounded synthetic fixture. The reference is a control baseline, not a fourth framework candidate. Every page includes a native checkbox, theme select, save-scope select, range input, color input, and submit button. The unreset HTML page appears in the same isolated Safari toolbar popup as the framework candidates.

The fixture keeps values in memory. It provides Adaptive, Light, and Dark themes, This website and Default scopes, brightness from 25 to 100, and a link color. The lower bound keeps the sample visible throughout the fixture's range. Editing a control updates the preview before save. A successful mock save updates the visible saved-values summary. This bounded fixture does not define production ranges, persistence, scope inheritance, or product semantics.

Each framework's own component testing library runs the shared eight-case suite. The HTML page uses the same cases through a DOM harness. Tests check initial controls, saved values, preview changes, save-status updates, loading and save states, errors, and document-order keyboard focus. JSDOM results do not prove Safari focus behavior or appearance.

## Native Safari qualification

The Owner reported that all four builds looked and behaved alike in a manual run in the dedicated modern Safari guest, including the requested native-control, Tab, Save, and reset checks (receipt `Sentinel_b04a668a8cf881918aa2c80dc52a76c5`). The report is smoke evidence; it does not record exact focus order, keyboard settings as found, VoiceOver results, controlled async failure, or per-variant captures.

The fixed-viewport comparison loaded the hash-verified pages in WKWebView and observed the shared `data-evaluation-ready="true"` marker. It did not exercise a Safari toolbar popup. Per the Owner's evidence direction, platform-only native focus and VoiceOver behavior remain unverified optional smoke; page results do not count as proof or failure. Actual extension CSP/preload behavior and offline startup remain separate checks before production merge. Oldest-platform runtime remains deferred to release.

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

| Candidate | JavaScript | CSS | JS and CSS, gzip level 9 | Page-ready median | Observed range |
| --- | ---: | ---: | ---: | ---: | ---: |
| React | 225,150 bytes | 986 bytes | 69,794 bytes | 48 ms | 48–121 ms |
| Preact | 19,615 bytes | 986 bytes | 8,126 bytes | 49 ms | 45–54 ms |
| Svelte | 46,123 bytes | 986 bytes | 18,144 bytes | 47 ms | 44–47 ms |
| HTML reference | 8,702 bytes | 986 bytes | 3,302 bytes | 42 ms | 42–43 ms |

The gzip column adds separate level 9 gzip sizes for JavaScript and CSS. The 20 page samples use five loads per build in the checked-in balanced order, a 336×600 WKWebView viewport, the default 40 ms fixture, and one document-start observer. The run was on macOS 27.2.1 with WebKit 22625 and an estimated 1 ms timer increment. Framework medians differ by at most 2 ms; React and Svelte ranges are separated by 1 ms, while the other framework ranges overlap. The HTML reference was faster in this run but is not a framework candidate. Five samples per build at this timer resolution do not establish a reliable framework speed ranking. This is page document-to-controls-ready time, not Safari toolbar-open time, first paint, or extension startup. Raw rows, summary, runtime metadata, and artifact hashes are retained in task-local scratch outside the checkout. These sizes and timings do not qualify Safari extension CSP or offline behavior. Static target and dependency evidence is separate from runtime evidence in [the platform-floor inventory](../evidence/dependency-floor.md).

The comparison uses platform-rendered native controls where suitable. It omits custom selects and CSS `appearance: base-select`; Safari 27's customizable select treatment would test a different control and does not establish the minimum OS floor. Production popup code, app manifest, Swift persistence, Xcode integration, shared resolver, existing workflows, and #33 files remain outside this task.

## Readiness gates and ownership

Before a draft is published, the local scope, local checks, and independent Standards and Spec review of the implementation candidate must be complete. The exact candidate must then pass required pull-request CI before readiness. A review of this documentation update does not replace implementation review. No PR has been published, so PR-triggered CI is not run.

## First integration slice

The Preact choice is an input to the separate #42 popup implementation. That work must consume the admitted #34/F3 and #36/F4 outputs. #36 remains open, and its interface depends on #33. This #34 decision does not define the #36 interface, change #33 persistence or schema, or authorize #42 implementation or publication.

Before production merge, retain the non-waived checks in the [evidence matrix](../evidence/local-qualification.md#selection-evidence-matrix), including controlled browser async errors and actual extension CSP/offline evidence. The page comparison records no speed winner and does not call for another toolbar-opening campaign. Platform-only native semantics remain optional smoke under the Owner's evidence direction. Keep the static floor and wrapper-build evidence separate from runtime; macOS 14/Safari 17 and iOS/iPadOS 17 runtime checks remain deferred to release. Use a separate hash-recorded test-only manifest set if the unchanged builds cannot expose controlled loading or error states. Complete applicable implementation review and collect required CI for the exact draft candidate before readiness.

The current inputs are candidate `6fc9c4100e26540a68c1a75dd9136abe682f60b8`, tree `331daf71472b05921b1845d9d4290fd211e3c288`, the matched popup outputs, the Owner-reported modern Safari smoke, and the verified floor-wrapper build and hash records linked from the [evidence matrix](../evidence/local-qualification.md#selection-evidence-matrix).

This record follows the approved Issue #34 plan and amendment. The scoped authorization and assurance are recorded in the [execution exception](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7718815108), [initial qualification contract](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7717061662), and [manual workflow exception](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7719833007).

References: [Apple Safari keyboard behavior](https://support.apple.com/guide/safari/keyboard-shortcuts-and-gestures-cpsh003/mac), [WebKit Safari 27 features](https://webkit.org/blog/18325/webkit-features-for-safari-27-0/), [Apple: Running a Safari web extension](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension), and [Apple: Safari Profiles](https://support.apple.com/en-sg/105100).
