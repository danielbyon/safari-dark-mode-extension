# WebsiteRenderer

`src/applied-effect.mjs` owns one document's renderer lifetime. The caller starts an effect after the existing receiver grants render authority and calls `dispose()` when the policy revision or generation, document or receiver identity, preview identity, finite access deadline, or renderer configuration changes. `isCurrent` checks those boundaries when callbacks run; it does not subscribe to them. The receiver remains responsible for cancelling resource reads when authority changes.

An effect suspends observation while Dark Reader writes or removes output. Its suspension depth is restored after notification or renderer errors. Disposal retires the effect first, then attempts observer shutdown, renderer cleanup, latest-value restoration, and lease disposal even if one step throws. Reentrant disposal cannot resume observation. The effect drains synchronous output records before observation resumes and filters later Dark Reader nodes and inline variables from website feedback.

`src/inline-style-lease.mjs` listens for hints from `main-world/inline-style-bridge.js`. The bridge associates each observed style declaration with its owner through weak references and sends a synchronous event to that element after a successful CSSOM write. The lease listens at the document and, after the first hint, directly on each owner element so it can record writes made after an element is detached. It restores the latest authored value and priority after renderer cleanup, then removes its listeners. The lease does not grant render authority.

The renderer adaptation also keeps a retained `adoptedStyleSheets` list observable after disable and reactivation. Its `replace()` wrapper returns the native promise unchanged, so website code can still observe native fulfillment or rejection.

Nested `CSSGroupingRule.insertRule()` and `deleteRule()` calls report their parent stylesheet. Deletion notifications force a rebuild so removed declarations do not remain in generated output.

Run `npm test`, `npm run lint`, and `npm run coverage` from this directory. Coverage instruments both isolated runtime modules; the MAIN-world injected bridge is exercised by the JSDOM tests and the bounded WKWebView control. `npm run build` replays the pinned historical adaptation and writes the candidate files plus their generated SHA-256 digests under `.build/`. The archived renderer generator and Issue #4 evidence remain unchanged.

`npm run test:browser-control` runs one bounded macOS WebKit `WKContentWorld` control with a synchronous test renderer and one deferred isolated-world write. It checks declaration ownership, synchronous cross-world delivery, renderer-output feedback suppression, immediate disable after an exact-value and exact-priority page write, and restoration after a detached owner receives a newer page value. This validates the mechanism; Safari shipping qualification remains separate.

## Memory limits

The frozen shadow-reachability probe (`52eae0342b607947522ce6f6526ac5954b290ceaee9d3ad81cb296fc6799a869`) ran with Node v26.14.0 and the same JSDOM fixture in both modes. With rendering off, it reported `rendered=0 active=[0,0,0] disabled=[0,0,0]`. The candidate renderer (`f8aa92f649d63ab8719fcd1f6274ce0fe9e1b1493b490b11da14494e33d61c77`) reported `rendered=40 active=[40,40,40] disabled=[40,40,40]` after twelve forced-GC samples. A prior one-host heap snapshot traced the retained host through JSDOM's document selector cache and a live `HTMLCollectionImpl`. The off control shows that this path depends on renderer activity in this fixture; the retaining objects belong to JSDOM's document model.

The cleanup code disconnects the document observer, clears the inline-style lease records and adopted-list session set, removes owner listeners, restores owned method wrappers, and gates pending replacement notifications on the renderer lifetime. The MAIN-world bridge keeps declaration owners weakly, and `tests/renderer-restoration.test.mjs` verifies restoration when the site retains an element. The JSDOM probe leaves collection timing inconclusive; it does not measure browser-process memory or responsiveness.

JavaScript sets no collection deadline for a `WeakRef` target. Reachability counts and forced-GC loops describe one run and cannot guarantee when an object will be collected ([ECMAScript `WeakRef` specification](https://tc39.es/ecma262/#sec-weak-ref-objects)). Issue #12 owns WebKit memory and responsiveness qualification. The WKWebView control in this package checks declaration delivery and restoration only.
