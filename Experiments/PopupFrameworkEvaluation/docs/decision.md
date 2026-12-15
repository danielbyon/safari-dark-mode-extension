# Evaluation decision record

## Current decision

No framework is selected. Native appearance and behavior in a real macOS Safari toolbar popup is a required selection criterion, and this host session did not load the isolated extension. An unverified candidate cannot be selected. Any reduction in approved selection evidence belongs to the Owner.

## Comparison design

The three framework candidates and the HTML reference share the same labels, control order, colorscheme hint, layout stylesheet, in-memory data, and async fixture. Each candidate uses its framework's current component-testing library. The reference is a plain HTML control set with no reset stylesheet and is not scored as a framework.

All four pages use a checked native checkbox, a native select, and a native submit button. The shared CSS does not set appearance, accent color, font, control colors, or focus decoration. Safari's control rendering remains part of the required observation.

The comparison includes:

1. Safari popup appearance in light and dark system appearance, including the host accent color and native control rendering.
2. Pointer interaction, keyboard focus order and focus indication, accessibility tree labels and status announcements, and asynchronous loading, success, and error states.
3. Exact framework, build-plugin, and test-library versions; emitted build target; static API and dependency compatibility for iOS 17, iPadOS 17, and macOS 14.
4. Build output size and local maintenance costs after the locked build succeeds.

The JSDOM tests provide semantic and interaction checks only. They cannot satisfy the Safari gate or prove real keyboard focus, appearance, assistive-technology output, or the deployment floor.

## Component and test ecosystem notes

The prototypes use native HTML controls because the matched control set does not need custom widgets. Framework-specific UI libraries were screened as options but are not imported or included in the candidate bundles.

| Framework | Test ecosystem used | Component option screened | Result |
| --- | --- | --- | --- |
| React | React Testing Library, DOM Testing Library, and user-event | React Aria Components 1.23.0 | It supports the pinned React 19 peer range and provides accessible composed controls. Its Select uses a custom listbox and popover, which would replace the native select under comparison. |
| Preact | Preact Testing Library, DOM Testing Library, and user-event | Oracle JET Preact components 21.1.0 | Oracle maintains a broad Preact component suite for its Redwood design system. The package expects Preact 10.29.1 while this candidate uses Preact 11.3.0; its npm metadata omits a license field and reports a 64.7 MB unpacked size. Adoption needs separate compatibility and license review. |
| Svelte | Svelte Testing Library, DOM Testing Library, and user-event | Bits UI 2.24.1 | It supports Svelte 5. Its Select uses a floating custom popup, which would replace the native select under comparison. |

The component-library notes are a static API and ecosystem screen. The test suites run each framework's own Testing Library adapter against the matched popup states.

React Aria Components reports Apache-2.0 licensing and React 19 peer support. Bits UI reports MIT licensing and Svelte 5 peer support. Oracle JET Preact's package metadata omits a license declaration. None of these component packages is installed in the candidates.

## Bundle measurements

The optimized outputs from the local build contain four files each: HTML, JavaScript, CSS, and manifest.

| Candidate | JavaScript | CSS | JavaScript and CSS, gzip level 9 |
| --- | ---: | ---: | ---: |
| React | 221,492 bytes | 377 bytes | 68,698 bytes |
| Preact | 16,300 bytes | 377 bytes | 7,020 bytes |
| Svelte | 42,372 bytes | 377 bytes | 16,681 bytes |
| HTML reference | 3,269 bytes | 377 bytes | 1,677 bytes |

The compressed figure adds separate gzip level 9 sizes for the JavaScript and CSS files. Each extension folder also contains its HTML page and manifest. These are local Vite outputs from this candidate; Safari load and runtime results remain unverified.

## Alternatives and exclusions

1. Custom controls and styled selects were excluded because the task requires platform-rendered Safari controls where suitable.
2. The evaluation omits `appearance: base-select`. Safari 27 ships the customizable select treatment, which answers a different visual question and does not establish the minimum OS support.
3. The plain HTML page is the browser-control reference for the three framework candidates.
4. Production popup, app manifest, Swift persistence, Xcode targets, shared resolver, and existing workflows remain outside this task.
5. Xcode conversion and signing are not used for the host. Apple documents a temporary extension-folder route; if that route requires settings changes, production identity, provisioning, or weaker evidence, the Safari lane stops.

## Evidence required before selection

For each of the four popup folders, record the same light and dark appearance, accent color, control appearance, pointer interaction, keyboard focus, accessibility tree, and async fixture states on the actual Safari toolbar popup. Record Safari Advanced “Press Tab to highlight each item” and macOS Keyboard Navigation settings as found; do not change them. Apple's keyboard guide describes webpage tab behavior, which is a confound for popup testing and does not establish toolbar-popup behavior.

Then bind the selected candidate to the locked package graph, the emitted Safari 17 and iOS 17 targets, the concrete APIs used, and compatibility evidence for the iOS 17, iPadOS 17, and macOS 14 floor. Safari 27.2 evidence applies to the installed host; separate evidence is required for the deployment floor.

The exact candidate must also pass local checks, independent Standards and Spec review, and the PR-triggered check in the task-owned workflow before readiness. The PR and its CI run are outside this implementation turn.

## Approval and ownership

This record follows the approved Issue 34 plan and its sections 5–6 amendment. The scoped implementation exception and assurance are recorded in the issue comments:

- [Execution and scoped exception](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7718815108)
- [Initial qualification and assurance](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7717061662)
- [One-time manual workflow exception](https://github.com/danielbyon/safari-dark-mode-extension/issues/34#issuecomment-7719833007)
- [Apple Safari keyboard behavior](https://support.apple.com/guide/safari/keyboard-shortcuts-and-gestures-cpsh003/mac)
- [WebKit's Safari 27 customizable select](https://webkit.org/blog/18325/webkit-features-for-safari-27-0/)

The Implementor owns only Experiments/PopupFrameworkEvaluation/ and the dedicated popup-framework-evaluation workflow. Production integration and any final framework decision remain outside this ownership.
