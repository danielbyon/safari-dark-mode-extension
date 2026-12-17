---
status: accepted
date: 2026-12-16
---

# Preact is the selected framework for the Safari popup

## Decision

Use Preact for the future component-based Safari popup. This records the Owner's #34 choice; it does not authorize production implementation.

The #34 comparison is throwaway evidence. Do not merge or port its fixture source, generated hosts, benchmark runner, experiment dependencies, package lockfile, or workflow into main, or maintain them there. Plain HTML was the reference control. React and Svelte were comparison candidates.

## Context

The production popup must look at home in macOS Safari and use platform-rendered controls where suitable. The Owner reported that all four variants looked and behaved the same, with no issues in the requested smoke. This is a qualitative parity report, not independent, criterion-level verification of each interaction or reset behavior. Exact Safari focus order, keyboard settings, accessibility-tree output, and VoiceOver remain unverified.

The matched synthetic fixture compared React, Preact, Svelte, and the HTML reference. All four passed the same eight component or DOM cases for control names and state, preview-before-save, saved values, loading, and modeled errors. The HTML build is a control, not a framework candidate. Preact had the smallest framework output and straightforward component/test-adapter glue in this fixture; this small comparison does not establish lower long-term maintenance.

| Build | JavaScript | CSS | JavaScript + CSS gzip | Page-ready median (range) |
| --- | ---: | ---: | ---: | ---: |
| React | 225,150 bytes | 986 bytes | 69,794 bytes | 48 ms (48-121 ms) |
| Preact | 19,615 bytes | 986 bytes | 8,126 bytes | 49 ms (45-54 ms) |
| Svelte | 46,123 bytes | 986 bytes | 18,144 bytes | 47 ms (44-47 ms) |
| HTML reference | 8,702 bytes | 986 bytes | 3,302 bytes | 42 ms (42-43 ms) |

The gzip values sum separate level-9 JavaScript and CSS sizes. Timing used 20 page samples, five per build in balanced order, a 336 × 600 WKWebView viewport, the same 40 ms fixture, and one document-start observer. It measured document-to-controls-ready marker time. Framework medians differ by at most 2 ms; the ranges overlap or are separated by 1 ms, and the estimated timer increment was 1 ms. These samples establish no reliable speed ordering. They measure a WebKit page, not Safari toolbar-popup opening, first paint, or extension startup.

## Qualification limits and integration gates

The configured JavaScript and CSS syntax targets include Safari 17 and iOS 17. Separately, the regular #76 evaluation macOS host has a 27.2 deployment target, so that host build is not a macOS 14/Safari 17 floor build.

Twelve successful Xcode builds were run for disposable test-only wrapper fixtures: four variants across generic macOS, iOS Simulator, and generic iOS destinations. Their recorded minimum deployment metadata is macOS 14 and iOS 17. These are build-only fixtures, not production wrappers or runtime tests. Runtime qualification on macOS 14/Safari 17 and iOS/iPadOS 17 remains deferred to release.

The smoke report does not establish VoiceOver or exact Safari keyboard behavior. Static asset and bundle checks do not establish extension-context CSP/preload behavior or offline startup; controlled browser async failure also remains unqualified. Before production merge, check native appearance in the integrated popup on real Safari, and verify extension-context CSP/preload, offline startup, and controlled browser async failure. Do not infer these results from the page comparison or wrapper builds.

Complete independent implementation review and required PR-triggered CI on the exact production candidate before readiness. In #42, consume the admitted #34/F3 and #36/F4 outputs; #36's interface remains governed by its #33 prerequisite. This ADR does not define those interfaces or authorize #42 implementation. No VoiceOver or popup-startup performance pass is recorded.

## Consequences

Preact is the framework input for the separately governed popup integration. The HTML reference, comparison apps, and evaluation infrastructure remain historical evidence, not production dependencies. The native Safari appearance requirement remains part of the popup contract.

## Reconsideration

Reconsider the framework only if the production integration shows Preact cannot meet the native appearance or required packaging and behavior. Base any change on comparable evidence from the integrated popup and obtain the Owner's decision; these page timings do not justify reopening the selection.

## Related records

- [Issue #34](https://github.com/danielbyon/safari-dark-mode-extension/issues/34) records the evaluation and its assurance.
- [Historical PR #76](https://github.com/danielbyon/safari-dark-mode-extension/pull/76) and its immutable [evaluation commit](https://github.com/danielbyon/safari-dark-mode-extension/commit/1bd0f9b9774001d24724fad099c85a1c34a72c9e) are evidence only; the experiment is not adopted.
- [Evaluation CI run 49927702842](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/49927702842) passed static/component checks and the Safari-host build; it does not qualify popup runtime behavior.
