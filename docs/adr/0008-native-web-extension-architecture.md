---
status: accepted
---

# Native TCA application with a shared Safari web extension

Use a Swift/SwiftUI native containing application on iOS, iPadOS, and macOS, with Point-Free's The Composable Architecture (TCA). Use Apple's StoreKit and iCloud facilities for purchases and optional preference sync. Use a shared Safari Web Extension implemented in TypeScript, HTML, and CSS for browser interaction, rule resolution, and rendering. The owner accepted a versioned preference model and App Groups/native messaging bridge, subject to platform feasibility testing.

## Rationale and boundaries

1. Native application features use TCA for consistent state management, composition, dependency injection, and testing. The browser runtime does not depend on TCA; preserve a narrow versioned contract between the native and web-extension sides.
2. The web-extension renderer executes within Safari's authorized website contexts. The containing app owns native onboarding, persistent configuration UI, and purchase flows. The bridge mediates shared settings and native entitlement evidence, rather than implementing independent purchase validation in JavaScript.
3. Safari separates the app, native extension, and browser scripts into sandboxed components. Content scripts cannot directly send native messages; extension background/UI scripts mediate. iOS containing apps cannot push messages directly into the extension's JavaScript. Validate refresh and propagation across browser/app lifecycle and suspended processes rather than assuming continuous execution.
4. Keep TCA as the required native application architecture. The experimental native packages retain TCA 1.26.2 as historical evidence; production uses current stable compatible releases under the approved roadmap dependency policy. Exact production resolutions remain implementation decisions. The owner approved iOS 17.0, iPadOS 17.0, and macOS 14.0 as v1 minimum deployment targets in [ADR 0004](0004-capability-based-os-support.md) and the [owner decision](https://github.com/danielbyon/safari-dark-mode-extension/issues/9#issuecomment-7505352381). Select and lock production dependency versions after reviewing API compatibility, extension safety, licensing, compiler requirements, and transitive dependencies; older-version exceptions or support changes require explicit owner approval. This ADR does not authorize dependency migration, experimental refactoring, or build-setting changes.
5. The rendering method and engine dependency are separate decisions. Do not assume that the reusable Dark Reader API or any alternate renderer has been adopted merely because the architecture is accepted.

## User-facing responsibilities

The Safari popup handles everyday browsing interactions; the containing app handles comprehensive configuration, onboarding, theme management, and commerce. Both surfaces share the same saved preference semantics rather than creating separate settings systems.

| Function | Safari popup | Native app |
| --- | --- | --- |
| Current website activation | Yes | |
| Pause Everywhere | Yes | Yes |
| Theme selection | Yes | Yes |
| Live webpage appearance adjustments | Yes | |
| Scope selection and saving | Yes | Yes |
| Manage all saved website rules | | Yes |
| Custom theme management | | Yes |
| Global appearance defaults | Yes | Yes |
| Scheduling | | Yes |
| Purchases and restoration | | Yes |
| iCloud configuration | | Yes |
| Appearance problem reporting | Yes | Yes |

The native application provides a representative sample webpage for theme previews using the same rendering component and appearance semantics where technically feasible; label it as a sample, not a guarantee for every website. The sample and configuration management remain available without valid purchase access, while actual website preview is access-gated. Live adjustments to the actual current website occur in the extension. Commerce remains in the native app. The reporting flow uses reviewed support email, not an upload service. Exact UI layout and platform handoff mechanisms remain subject to design and feasibility testing. Specify native rule editing by existing rule, user-entered address or explicit address handoff without assuming the containing app knows Safari's current page. Specify first-run onboarding/skipping, permission recovery, and neutral access-state display separately from Safari extension enablement.

Accepted by the owner in Q53 (2026-11-24) and Q55 and Q62 (2026-11-25).

Sources: [Apple Safari native messaging and app groups](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension); [Point-Free TCA](https://github.com/pointfreeco/swift-composable-architecture) (MIT license).

## Production amendment — owner-approved v1 roadmap revision 3

The [approved roadmap §4.1–4.4](../plans/v1-release-roadmap.md) (Q10–Q27, Q28–Q30; [approval and review provenance](https://github.com/danielbyon/safari-dark-mode-extension/issues/31)) selects one multiplatform Xcode project with appropriate app and extension targets, thin host targets and shared feature/domain Swift packages. SwiftUI, Swift Concurrency, TCA, SQLiteData, Swift Dependencies, Swift Navigation, SnapshotTesting and Prefire are required; prefer StructuredQueries for SQLiteData and adopt other approved Point-Free utilities when materially useful. Prefer maintained library and platform idioms over first-party general-purpose infrastructure. Promote useful experimental behavior and tests incrementally without binding production to pilot layout, schema or dependency versions. See [ADR 0003](0003-local-rendering-and-preference-sync.md) for production persistence and synchronization.

Keep WebsiteRenderer a separate JavaScript component and the browser runtime framework-independent TypeScript. Preserve the one bundled TypeScript preference resolver adopted in [Issue #5](https://github.com/danielbyon/safari-dark-mode-extension/issues/5) across the browser extension and native offline sample, including applicable identity, inheritance, normalization and recovery semantics and conformance vectors. Do not duplicate resolution in the native UI. For the Safari popup, evaluate a maintained UI framework and standardized native-Safari-like component ecosystem through bounded representative evidence (not vanilla TypeScript popup or a proprietary component/state framework). Testability, accessibility, extension CSP, minimum platforms, bundled offline operation and startup/maintenance cost matter; the specific framework remains [F3](https://github.com/danielbyon/safari-dark-mode-extension/issues/34)'s decision. Native features follow platform-appropriate SwiftUI/HIG and use deterministic reducer/effect and snapshot tests; unique platform integration controls remain necessary where applicable.

Use a controlled development-only access provider at the native dependency boundary that exercises the same authority contract. Structurally exclude it from TestFlight/App Store artifacts; never remove production permission/access/pause guards. Separate debug identities are a preference subject to cost and competing-extension evaluation, not a mandatory design. Distribution, pre-v1 compatibility and release-branch/CI decisions and their invariants are recorded in the approved roadmap §4.4 and §6. This amendment records accepted architecture, not individual task admission, signing, provisioning or runtime qualification.
