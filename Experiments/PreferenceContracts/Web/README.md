# Preference Contracts Web

This package implements the browser receiver and appearance observer for the native-dark policy.

## Receiver lifetime

`DocumentReceiver` checks each decision against the current authority, generation, document, and renderer configuration. When those inputs and eligibility stay unchanged, a stylesheet notification calls `AppliedEffect.refresh()` on the current effect. The receiver keeps its observer and valid pending resource reads alive.

A new policy revision or generation, navigation or receiver replacement starts a new lifetime. A change to the preview identity, finite access deadline, or renderer configuration does the same and cancels the old work.

Appearance sampling uses Foundation F's `withOutputSuspended()` interface to remove renderer output while reading the website's appearance. The receiver checks authority and generation after the read and before applying an effect. A revocation or newer decision during sampling cannot apply stale work.

## Renderer resource access

`createRendererResourceLoader()` connects Dark Reader's resource hooks to the active receiver. Each frame checks its own eligibility and host grant, including same-origin requests. The loader omits credentials, rejects redirects, caps each response at 16 MiB, and forwards cancellation to transport. When a grant changes, the receiver cancels pending reads for that origin. Ending the effect aborts remaining requests. Larger responses are refused, leaving the website's authored styles and requests intact.

## Stylesheet observation

`NativeAppearanceMonitor` combines DOM, media-query, and CSSOM signals. It observes ordinary and adopted stylesheets, nested rule edits, deletion-only changes, in-place adopted-list edits, and stylesheets in open shadow roots. It also observes open roots attached later. Renderer output writes do not feed back as website changes.

Page notifications are untrusted hints. The monitor resolves primitive stylesheet and root addresses against the live document and open shadow roots before refreshing a sheet or observing a root. A notification can request reevaluation; it cannot grant rendering authority or resource access. The monitor ignores unresolved addresses.

During the bounded strict-CSP WKWebView control, edits to constructed sheets created in the page world update generated renderer output automatically. The isolated receiver resolves each adopted-sheet address against the live document and reads the sheet's current rules. The bridge sends no stylesheet snapshots. This control verifies the L2 mechanism; it does not establish Safari compatibility.

After a successful `CSSStyleSheet.replace()`, the bridge sends a refresh notification. Its chained promise preserves the native receiver, arguments, synchronous exceptions, fulfillment value, rejection reason, and ordinary unhandled-rejection reporting. The accepted compatibility boundary allows a different promise identity and one additional microtask. A notification or refresh failure does not reject a successful replacement. Retired observers ignore replacements that finish later.

## Validation

Run the package checks from this directory:

- `npm test`
- `npm run lint`
- `npm run typecheck`
- `npm run coverage`

On macOS, `node tests/strict-csp-browser-control.mjs` runs a bounded WKWebView control with the real receiver and generated renderer. It verifies page-to-isolated notification delivery and automatic output updates under strict CSP. This is L2 mechanism evidence. It does not qualify production Safari integration or platform behavior.
