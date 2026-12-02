# Issue #4 closeout amendment proposals

Prepared for review only. No GitHub issue was edited, created, linked, or closed.

## Issue #4 — Compare rendering engines and determine implementation direction

Add the following closeout section while retaining the historical candidate results and prior sequencing decisions:

### Feasibility disposition

The competitor investigation is complete for Issue #4. Competitor parity and competitor-relative performance are optional supporting evidence, not acceptance or release gates.

Adopt the corrected Dark Reader adaptation as the initial rendering implementation baseline, conditional on the product's remaining qualification. This is not a production-readiness decision. The exact upstream provenance, corrected artifact hashes, measured capabilities, confirmed gaps, NOT_RUN conditions, and reconsideration criteria are recorded in ADR 0010 and the final feasibility summary.

Transfer runtime architecture and authorization contracts to Issue #5, measurable product gates to Issue #8, and integrated Safari qualification to Issue #12. Use the proposed follow-up issue drafts for missing renderer controls, stylesheet/native-dark integration, and detached shadow-tree cleanup. Do not begin Issue #5 until this Issue #4 closeout has been reviewed.

Issue #4 remains open pending review of this record and its draft PR.

## Issue #8 — Establish competitive rendering qualification and release gates

Suggested title: Establish product rendering qualification and release gates.

Replace competitor-relative language in the current acceptance criteria with:

### Product-owned qualification gates

- Define measurable rendering quality and website-functionality criteria for the product's supported content.
- Define applicable accessibility gates, including controlled text, interface, focus, and graphical contrast behavior.
- Define performance and resource-use criteria for CPU, memory, battery impact, responsiveness, flashes, and first paint.
- Define required permission, isolation, disable/restoration, and preference checks for the integrated extension.
- Retain representative website qualification.
- Set the numerical thresholds and sampling method in this issue; Issue #4 does not set them.
- Treat Dark Reader, Noir, and other market data as optional evidence only when it informs a specific product or engineering decision. Do not require parity.

## Issue #12 — Qualify integrated Safari extension lifecycle, isolation, and restoration

Add to its acceptance criteria:

- Qualify the actual integrated candidate in Safari against the product-owned gates from Issue #8.
- Exercise authorization, popup delivery, document and frame isolation, page/resource loading, lifecycle transitions, disable/restoration, and applicable pending-work cleanup.
- Record candidate hashes, host/browser conditions, direct observations, and limitations. Mark unavailable trusted-origin or browser conditions NOT_RUN.
- Include first-paint and flash behavior, responsiveness, CPU, memory, website functionality, accessible appearance, and the known detached shadow-tree retention limitation.
- Keep direct page messages, loader enforcement, and Safari transport outcomes distinct. A missing authorization result must never grant privileged access.
- Do not impose competitor parity as a qualification criterion.

## Issue #5 dependency

No amendment is proposed. Preserve the dependency on a reviewed renderer decision and do not begin Issue #5 in this closeout. The conditional selection in ADR 0010 supplies the renderer direction after Issue #4 review; it does not complete Issue #5's runtime contracts.

## Proposed follow-up issue drafts

The open issue inventory contains no dedicated implementation issue for these renderer obligations. These are proposed scopes only; no issue numbers are assigned.

### Proposed: Implement first-party appearance controls and accessible rendering adjustments

Implement product-owned independent link color, saturation and warmth controls, optional content-image dimming with a default-off behavior, and the contrast adjustments needed for controlled text, form, focus, SVG, canvas, and chart content. Keep preference resolution and persistence with their existing contracts. Require fixture coverage showing that compatibility fixes do not grant eligibility or overwrite deliberate appearance choices.

### Proposed: Integrate native-dark detection and stylesheet change handling

Integrate native-dark detection with repeated reevaluation and deliberate user overrides. Generalize CSSOM invalidation to the relevant stylesheet types and mutation APIs, including adopted stylesheets. Treat page-world notifications as untrusted hints; they must not authorize rendering or privileged access. Preserve strict CSP and test that page-owned wrappers cannot cross the authorization boundary.

### Proposed: Bound renderer cleanup for detached shadow-tree effects

Resolve the reproduced detached shadow-tree element-retention limitation. Verify removal, reinsertion, disable with pending work, latest website-authored state, and release of elements no longer referenced by the page. Keep actual Safari memory and responsiveness qualification in Issue #12 and Issue #8.

## Explicitly unchanged issue scopes

- Issue #6 continues to own preference persistence and iCloud synchronization.
- Issue #7 continues to own StoreKit access and entitlement lifecycle.
- Issue #9 continues to own supported OS version decisions.
- Issue #12 remains the integrated Safari qualification destination; it does not replace the implementation follow-ups above.
