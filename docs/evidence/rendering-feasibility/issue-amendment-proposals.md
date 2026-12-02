# Issue #4 closeout amendment proposals

Prepared for owner review. No GitHub issue has been edited, created, linked, labeled, or closed. The text in each fenced block is the exact proposed issue text. Owner notes outside those blocks describe how the amendment fits the existing issue and are not part of the proposed text. The implementation drafts have no issue numbers until approved and published.

## Proposed amendment for Issue #4

**Amendment scope:** Add the following section to Issue #4. Keep its existing acceptance criteria and the owner-approved sequencing amendment. The implementation drafts in this document do not authorize implementation.

~~~markdown
### Feasibility disposition

The investigation provides enough evidence to identify an initial rendering direction. ADR 0010 records the corrected Dark Reader adaptation as a conditional baseline for further qualification. This direction does not select the production engine, establish production readiness, or close Issue #4.

Dark Reader and Noir comparisons may answer specific product or engineering questions. Competitor parity, comparative advantage, and competitor-relative performance are not acceptance or release gates. Record unavailable comparisons as `NOT_RUN`.

ADR 0010 and the final feasibility summary record candidate identities, source provenance, measured capabilities, confirmed failures, open obligations, and conditions for reconsidering the direction.

### Requirements carried forward

All existing product and security requirements remain in force. They include dynamic content and styles, reversible rendering, native-dark behavior, independently authorized frame and resource access, appearance controls, media preservation, semantic states, and applicable WCAG 2.2 AA behavior.

Transfer product-owned release measures and thresholds to Issue #8, runtime architecture contracts to Issue #5, and integrated Safari qualification to Issue #12. Do not begin Issue #5 until the Issue #4 closeout has been reviewed.

Issue #4 remains open until the owner reviews its closeout evidence.
~~~

## Proposed amendment for Issue #8

**Amendment scope:** Add these criteria to Issue #8. Keep its title, existing prerequisites, and all unrelated accepted requirements, including its existing transfer of lifecycle and browser-integration execution to Issue #12. Remove only the competitor-relative release gate described in ADR 0010.

~~~markdown
### Rendering qualification and release gates

- Define an owner-approved corpus of approximately 30–50 representative websites, supplemented by deterministic fixtures. Cover content, commerce, forums, documentation, social sites, dynamic applications, native-dark pages, forms, controls, SVG, media, charts, and authorized frames. Fixtures supplement the website corpus; they do not replace it.
- Define repeatable, product-owned measures and severity levels for readability and contrast, functionality and visual breakage, media fidelity, native-dark false positives and negatives, flashes, restoration, responsiveness, memory, and sustained activity. Record the candidate, platform, page state, settings, and cache or network conditions. Mark unavailable results `NOT_RUN`.
- Keep an independent critical-failure gate: there must be no known critical product regression in the approved supported scope. Do not average away a critical failure. Do not waive a known in-scope P0 or P1 finding.
- Qualify product-controlled code, every unmodified built-in theme, and generated adaptive output against applicable WCAG 2.2 AA criteria. Cover controlled color roles and states, text and non-text contrast, focus, and rendered fixtures. Record regressions caused by product transformations without claiming full conformance for third-party websites.
- Verify accepted customization and inheritance behavior, including scoped overrides, field-by-field inheritance, Use My Theme, eligible previews, and accessible recovery. Treat these as product requirements. A user-selected low-contrast value may be allowed where approved customization rules permit it; that choice does not excuse broken controls, changes to preserved media, or inaccessible recovery.
- Set product-owned thresholds for CPU, memory, battery impact, responsiveness, first paint, and flashes. Do not require Dark Reader or Noir parity. Use comparative measurements only when they support a specific decision.
- Define proportionate coverage for preference resolution and activation, TCA reducers, adapters and browser integration, and Safari or physical-platform qualification. Prefer deterministic tests for application-owned behavior and small manual controls for browser-dependent behavior. Avoid unnecessary frameworks and brittle UI automation.
- Qualify every supported platform and the candidate OS floor established by Issue #9. Distinguish supported, limited, unavailable, and `NOT_RUN` behavior.
- Obtain owner approval for the corpus, measures, thresholds, and platform coverage, then freeze them before final qualification. Do not change the gates after observing final results. Issue #4 feasibility evidence is not a release pass.
~~~

## Proposed amendment for Issue #12

**Amendment scope:** Add the following final-qualification requirements. Keep all existing prerequisites and T2-L1 through T2-L6 criteria.

~~~markdown
### Final qualification requirements

- Run the approved Issue #8 protocol on the intended integrated candidate and every supported platform/build selected through Issue #9. Maintain a candidate-bound matrix of `SUPPORTED`, `LIMITED`, `UNAVAILABLE`, and `NOT_RUN` behavior, methods, expected and actual results, severity, product impact, and limitations.
- Use the owner-approved representative website corpus and deterministic fixtures. Preserve earlier evidence when the candidate and conditions still match; repeat a control only when a change invalidates its evidence.
- Do not complete final qualification while a known critical regression, unauthorized rendering or reading, or in-scope P0/P1 finding remains. Do not infer a pass from synthetic tests or probe-only observations.
- Qualify permission-aware frame activation and resource loading after the work in the issue titled "Implement permission-aware frame rendering and resource loading" is complete and the Issue #5 architecture contract is in place. Keep browser permission, resource-loader enforcement, and Safari transport outcomes distinct.
- Record remaining platform limitations and `NOT_RUN` conditions. Do not broaden permissions or weaken the candidate guard to turn an unavailable control into a pass.

Issue #12 is the integrated qualification destination and remains distinct from implementation work.
~~~

## Proposed implementation issue drafts

The following drafts have no issue numbers and have not been published. Their titles describe product behavior rather than a task or probe stage. Each fenced block contains the proposed issue body.

### Implement appearance customization and accessible rendering

~~~markdown
### Dependencies

- Conditional renderer direction in Issue #4.
- Preference, inheritance, and lifecycle contracts in Issues #5 and #6.
- Product measures in Issue #8 and platform floors in Issue #9.
- Issue #12 qualifies the integrated result.

### Acceptance criteria

- Implement independent background, text, and link colors, plus brightness, contrast, saturation, and warmth controls. Content-image dimming defaults to off and excludes interface icons and video.
- Preserve accepted scoped customization and inheritance behavior. Resolve preferences through approved first-party contracts; do not add a second preference resolver.
- Meet applicable WCAG 2.2 AA criteria for product-controlled text, controls, focus, SVG, canvas, and chart output in approved fixtures.
- Preserve photos, screenshots, artwork, video, and semantic chart distinctions unless the user deliberately changes a supported control.
- Apply compatibility fixes only after the complete eligibility decision. Verify that the fixes do not grant access, change saved preferences, or override a deliberate appearance choice.
- Add deterministic regression coverage for control independence, defaults, customization, inheritance, accessibility, and preserved media. Record unsupported behavior without claiming coverage.
~~~

### Preserve native dark mode and refresh stylesheet changes

~~~markdown
### Dependencies

- Issue #4 renderer evidence.
- Issue #5 lifecycle and authorization contracts.
- Issue #8 product gates.
- Issue #12 qualifies Safari behavior after implementation.

### Acceptance criteria

- Detect initially dark and initially light pages, light pages with dark hero regions, CSS-only appearance changes, and independent site-controlled transitions.
- Exclude only positively identified renderer output. Do not use broad classes or selectors that can match website-owned stylesheets.
- Preserve each site's disabled stylesheet state and authored contents. Detection must not enable, disable, rewrite, or remove a site-owned stylesheet.
- Reevaluate on bounded site signals without reacting to renderer writes. Respect deliberate Use My Theme choices and verify repeated reevaluation.
- Refresh relevant stylesheet changes, including supported CSSOM operations and adopted stylesheets, under the existing strict-CSP fixture. Do not weaken CSP or add unbounded polling.
- Treat page-world notifications as untrusted hints. They cannot authorize rendering or privileged access. Remove temporary wrappers and observers on disable, and verify that page-owned wrappers cannot cross the authorization boundary.
- Add deterministic tests for ownership, disabled-sheet preservation, updates, teardown, and repeated transitions. Reserve Safari-specific claims for Issue #12.
~~~

### Preserve website state during renderer cleanup

~~~markdown
### Dependencies

- Issue #4 restoration findings.
- Issue #5 lifecycle and ownership contracts.
- Issue #8 resource criteria.
- Issue #12 qualifies Safari restoration and resource behavior.

### Acceptance criteria

- Preserve the latest website-authored inline value on disable, including a write whose value and priority exactly match the renderer's current output. Cleanup must not infer ownership from value equality alone.
- Add a deterministic regression using the existing collision fixture: enable rendering, have the page write the renderer's exact inline value with the same priority, disable rendering, and verify that the website's latest write remains.
- Recover a detached renderer style container without losing website stylesheet updates. Verify later stylesheet insertion, element detachment and reinsertion, and disable while renderer work is pending.
- Remove only effects positively identified as renderer-owned. Preserve site-owned stylesheets, metadata, input values, focus, and the latest authored state.
- Release detached shadow-DOM elements that are no longer reachable from the page while retaining the ability to restore elements still referenced by the website.
- Cover repeated and reentrant activation, pending work, failure cleanup, and reinsertion in deterministic tests. Measure Safari memory and responsiveness in Issue #12.
~~~

### Implement permission-aware frame rendering and resource loading

~~~markdown
### Dependencies

- Issue #4 renderer decision.
- Issue #5 architecture and authorization contract.
- Issue #7 authoritative product-access result, where required.
- Issue #8 product gates and Issue #9 supported-platform floors.
- Issue #12 qualifies the completed implementation.

### Acceptance criteria

- Inherit approved top-level appearance settings into eligible frames while checking browser permission independently for each frame and resource. A top-level grant must not authorize an otherwise denied frame.
- Before rendering a frame or reading a resource, verify current authorization and valid product access. Unknown, stale, denied, or revoked state fails closed.
- Check nested imports, redirects, and resource URLs at the loader boundary. Stop pending reads when authorization is revoked or the owning document is replaced.
- Keep candidate-guard rejection, loader enforcement, and Safari transport outcomes separate in logs and evidence. A transport failure must not count as authorization.
- Add deterministic tests for allow and deny paths, nested resources, redirects, stale decisions, document replacement, and revocation during a pending read.
- Use approved trusted-origin controls and existing narrow permissions. Do not broaden host access or weaken the upstream guard to obtain a passing result.
- Record supported Safari/version behavior and unresolved cases in Issue #12.
~~~

## Naming and publication notes

Use the glossary terms in `CONTEXT.md` for issue titles and implementation names. The pinned policy requires task-independent names in code, fixtures, scripts, maintained documentation, and configuration strings, including inside task-named worktrees. Independent review flagged the current probe's feasibility-specific package and display names. They remain unchanged to preserve the frozen package bytes; any rename requires a separately authorized candidate and new artifact hashes.

No labels or issue numbers are assigned to these drafts. Apply the repository's triage labels only after the owner approves publication and readiness.
