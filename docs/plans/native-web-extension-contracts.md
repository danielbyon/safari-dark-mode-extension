# Native preferences and Safari document contracts

These contracts describe the first-party boundary for the SwiftUI/TCA application and shared TypeScript Safari extension. The feasibility study exercises local behavior with system SQLite and a bundled resolver. The evidence record identifies which operations have reached Safari. [Findings](../evidence/architecture-contracts/findings.md)

## 1. Components and trust

| Component | Inputs, authority and output |
| --- | --- |
| Containing app | SwiftUI and TCA own onboarding, permission recovery, native configuration, theme editing, scheduling, sample preview, purchases and restoration. An existing rule, an entered address or an explicit handoff identifies the editing target. |
| Native mutation service | Both native processes use the same service and store. The service validates a versioned command and commits it atomically. The app process need not remain alive to hold a lock or supply defaults. |
| Native extension handler | Serve a small state read, a bounded preference mutation or an access-result read. Report the committed revision or the reason a request failed. StoreKit evidence originates in native code. |
| Extension background | Bind packaged popup intent to the correct editor and document. Read current native state, resolve the top-level settings and send scoped decisions to independently authorized receivers. Reconstruct on wake, focus, navigation and reconnection. |
| Popup | Show effective values and their sources. The person using the popup explicitly chooses the save target. Temporary tab activation, explicit preview, persistent scoped activation and durable device pause are distinct actions. |
| Isolated content script | Own one document's renderer handles, native-dark observation and pending reads. Consume its resolved projection. A page-originated event can request a fresh check only. |

Use request/reply on iPhone, iPad and Mac. A macOS application notification may prompt another revision read. On iOS, background or extension UI scripts initiate native messaging. Content scripts route through trusted extension code. Refresh on launch, popup open, foreground, permission changes, navigation, reconnection and native validity or schedule boundaries. Test how quickly an already-visible idle page observes a native pause or access loss before promising a deadline. [Apple native messaging](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension) · [Apple nonpersistent background guidance](https://developer.apple.com/documentation/safariservices/optimizing-your-web-extension-for-safari)

A state read returns the current committed revision and the settings needed by its caller. After an interrupted read, reopen the store and read the current revision. A failed or incompatible read cannot establish fresh positive authority. If an existing preference row contains an unreadable value, the native service reports the read failure. Falling back to defaults could override a saved Off rule. The resolver treats malformed values in an authoritative committed snapshot as an invalid snapshot. Imported rows with malformed values remain quarantined, and an explicit Off in the same row still applies to eligibility. Invalid or migrated scope identities remain quarantined under the existing URL migration rules. When an authoritative read is unavailable or invalid, the receiver closes, releases its owned effects and cancels pending resource reads. Preference repair and recovery remain available. Keep wire version, storage schema, preference revision, native access revision and browser receiver identity distinct.

## 2. Save admission and persistence

1. Only explicit native UI and packaged popup commands initiate persistent preference mutations in this study. The Safari-scoped pause shortcut may issue only its device-local pause/resume command. Configuration management remains available when rendering access is inactive, refreshing or unknown.
2. Bind the popup using the browser's sender metadata and verified extension UI connection. Record its editor generation, tab, top-level document, navigation generation, chosen canonical scope and observed target incarnation. An operation cannot supply its own sender identity. Before dispatch, recheck the binding after any asynchronous lookup. A newer observed navigation for the bound receiver invalidates every pending save for the old page, even if its lookup started first. A failed or obsolete lookup from a superseded edit leaves the current draft alone.
3. Admission freezes the target, action, base revision, operation ID and edited fields as the trusted handler dispatches to the native service. Dismissal, reload, replacement and observed top-level URL changes discard the draft. Retargeting carries the edited fields into a new generation. An admitted command can finish against its original target after the popup closes. Reopening an editor cannot turn an abandoned draft into a save.
4. In the version-one mutation, an omitted field keeps its saved override and an explicit null removes it. A create requires observed absence. An update or deletion requires the original incarnation. The store compares the affected fields against the edit's base revision. Disjoint changes can commit. Overlapping stale changes, including edits to a deleted or recreated target, return an error without partial application. A fresh explicit edit can use the new state. An outstanding edit never follows a replacement theme into a different target.
5. Commit the mutation, monotonically ordered revision and retry receipt in one transaction. Store a SHA-256 digest of the complete canonical request and compare it on ID reuse. An identical retry returns the original result even if the target was subsequently deleted. A different payload with the same ID fails. A caller receiving an uncertain transport outcome retains the admitted command's ID. Only a correlated acknowledgement may complete the originating editor generation. A later state refresh may advance another editor's view without clearing its draft.
6. The native service accepts the canonical identity exactly as supplied after structural and version checks. It rejects unsupported representations. Reinterpreting a failed path as its host, deriving a domain through an unknown suffix table, or quietly repairing a malformed synced key would widen the rule. Invalid imported identities are candidates for explicit repair, outside normal matching.

The experiment uses one local transaction order. Optional sync needs a separate cross-device edit order, deletion handling and replacement history. Sync the theme collection, global appearance defaults and saved site rules including activation overrides. Keep device default activation, schedule and Pause Everywhere local. Drafts, tab overrides, visited addresses and grant histories have no place in the sync payload. A private visit creates no rule. An explicit private-context save must explain that the setting applies beyond Private Browsing and may sync. [Preference and sync decisions](../adr/0003-local-rendering-and-preference-sync.md)

## 3. Appearance, recovery and the native sample

Resolve global defaults, registrable domain, exact hostname, every matching section in increasing specificity, and the exact page. Each scope contributes only its explicit fields. Select the reusable theme independently, then apply the explicit appearance overrides to its base. Return a source for each effective value. A named theme edit affects its references. Saving a website adjustment or a new default does not edit that named theme.

An explicit removal reveals the next applicable source. Evaluate the editor's draft as hypothetical sets and removals at its selected scope against the latest saved revision. With hostname links blue, page links green and a draft hostname edit to yellow, the page still shows green. The source is the page rule. Retargeting preserves the edits and recomputes their effect. Save as Default writes only those edits at global scope. Save for This Website uses the selected scope, initially the exact hostname. Explain the resulting saved appearance after removing the preview.

Ordinary DOM changes retain preview. Dismissal, reload, document replacement and any observed top-level URL change, including path, query, fragment or SPA history changes, invalidate it. On discard re-read the current saved settings. When guiding a user back to a built-in, show the owning scopes, explain the wider consequences of each removal and remove only selected overrides. Reevaluate after every step. The unmodified label requires every applicable appearance override to be gone. Use accessible labels and focus order, announce changed values and inherited sources, and give the user a recovery path that works without distinguishing colors.

Built-ins are immutable. Editing a reusable built-in creates a custom copy in the theme editor. Deleting a referenced custom theme requires an explicit replacement. Follow a valid replacement chain. On missing or cyclic replacements restore inheritance, with a valid built-in at the root. Preserve unrelated fields and narrower overrides. [Inheritance and recovery](../adr/0002-scoped-preference-inheritance.md) · [Appearance controls](../adr/0007-first-release-appearance-controls.md)

The native interface for retiring a referenced theme takes its original incarnation, the chosen live replacement, the observed revision and an operation ID. One transaction must validate both identities, retire the original and record the replacement. A racing deletion, a self-reference or a cycle fails the transaction. Version one can represent only a plain deletion, so the study refuses every custom-theme delete. Site-rule deletion remains available. The shared resolver exercises valid, missing, chained and cyclic replacement records.

The native UI remains SwiftUI/TCA. Its candidate WebKit integration runs the same bundled JavaScript artifact used by the extension adapter and displays an explicitly labeled local sample. Use no external navigation, network dependency or active Safari tab. Pass user-entered values as data and reserve mutations for native UI commands. Loading or evaluating sample content grants no mutation capability. Retain the draft and report unavailable resolution if WebKit fails. A native persistence round trip must preserve the resolver's exact key.

## 4. URL identities

| Input or change | Expected boundary |
| --- | --- |
| Exact `/docs`, `/docs/`, `/docs-old` | Exact paths differ. Section `/docs` covers itself, `/docs/` and descendants. Section `/docs/` excludes the bare path. Neither section includes `/docs-old`. |
| `/docs/api/auth/x` | Broader section fields survive wherever narrower matching sections and the page have no override of their own. |
| `/Docs/a`, `/docs/a`, `/docs//a` | Preserve case and empty segments, including trailing slashes. |
| `%2F`, `%2f`, `%5C`, `%7E`, `~` | Preserve encoded separators and serialized path distinctions. Reject ambiguous new or migrated inputs, including lossy dot-segment normalization and malformed escapes. |
| Unicode and ASCII IDNA, mixed host case, terminal dot | Use canonical ASCII host spelling and keep the terminal-dot distinction. |
| IPv4, IPv6, localhost, single-label and suffix-only hosts | Exact host/path scopes where valid. Offer domain scope only where the suffix data establishes a registrable domain. |
| HTTP/HTTPS, different ports, query and fragment | Share the persistent host/path rule. Use the actual browsing context for permission and observe top-level URL changes for preview invalidation. |
| `a.example.co.uk`, `alice.github.io`, `bob.github.io` | Respect public, private, wildcard and exception boundaries. The two hosted tenants have independent domain scopes. |
| Added/removed suffix, unrecognized version, duplicate or malformed identity | A migration must prove that matching cannot expand. Retain a provably safe interpretation or withhold the rule pending repair. |

SQLite must compare and index serialized scope keys with binary collation. A case-insensitive key could return a rule saved for `/Docs` on `/docs`. Both sides of the wire use the ECMAScript trim set to recognize blank field values while preserving the original nonblank text.

The examples below show the components that enter storage. The domain key also carries the suffix-table version. Website permission still uses the actual origin and browsing context.

| Explicit selection | Stored key components | Matches | Excludes |
| --- | --- | --- | --- |
| Section at `https://www.example.com/docs` | `section, www.example.com, /docs` | `http://www.example.com:8080/docs/api` | `/docs-old`, `/Docs`, a sibling host |
| Page at `https://www.example.com/docs/?q=1#top` | `page, www.example.com, /docs/` | Same path with a different query or fragment | `/docs`, `/docs//` |
| Page at `https://BÜCHER.example.com.:8443/Docs/%2F` | `page, xn--bcher-kva.example.com., /Docs/%2F` | The same rooted ASCII host and exact serialized path | Undotted host, lowercase `%2f`, or a literal slash |
| Domain at `https://docs.alice.github.io/` | `domain, alice.github.io, tldts-7.6.4` | `mail.alice.github.io` | `bob.github.io` and `github.io` |
| Host at `http://127.0.0.1/` | `host, 127.0.0.1` | HTTPS and other ports on that exact host | Other IPs and shorthand numeric input |
| Historical domain `bytemark.co.uk.` from tldts 6.1.86 | Quarantined with its original identity | None pending repair | The whole subtree, including former delegated tenants |

The shared fixtures contain the full input, expected key or error, and positive and negative matching cases. [Conformance fixtures](../../Experiments/PreferenceContracts/Fixtures/resolver-vectors.json)

## 5. Rendering decisions and restoration

Resolve the top-level website's appearance, Use My Theme policy and activation from a valid committed snapshot. Temporary tab activation precedes saved scoped activation, which precedes the device default. Then decide separately for each document. Current Safari permission, native access within its finite validity or accepted non-expiring state, and Pause Everywhere off are prerequisites. Explicit preview may bypass ordinary activation and native-dark preservation. A bundled fix receives the completed eligibility result.

| Inputs | Result |
| --- | --- |
| Shared activation Off, light child | Neither document renders ordinarily. |
| Activation On, native-dark parent, authorized light child | Preserve the parent. Render the child using the inherited appearance. |
| Light parent, native-dark child | Render the parent. Preserve the child unless deliberate Use My Theme applies. |
| Authorized siblings of opposite native appearance | Each follows its own native appearance, including subsequent independent changes. |
| Authorized parent, denied child | The child receives neither rendering nor privileged reads. |
| Explicit preview on a saved-Off or native-dark document | Apply eligible preview and its bundled fix. Each denied document, invalid access result, or active pause independently blocks rendering. |

An embedded host's saved rules apply when the host is visited at top level. The document's own transformed output is insufficient evidence of a website-controlled dark appearance. Use My Theme alone never activates a page. [Website rendering scope](../adr/0006-website-rendering-scope.md) · [Bundled compatibility fixes](../adr/0009-bundled-compatibility-configuration.md)

Website permission withdrawal retires that receiver connection and cancels pending work. Regrant requires a new verified connection and a fresh policy read. Each eligible document schedules a check at a finite native validity deadline and checks again on resume.

Bind decisions to browser-provided tab/frame identity and the current top document, receiver, connection and navigation generation. Prefer browser-provided document identity wherever supported. An isolated-world identifier requires a verified sender binding. On disconnect, revocation, replacement or superseding state, cancel pending work. Recheck document eligibility and the current resource grant at the loader, including every import and redirect, before reading and before using the result. A loader must be able to check the destination before following a redirect. Where a transport cannot expose or constrain a hop, decline that read.

Keep a handle for each owned effect. Reentrant disable, unsubscribe or late completion must preserve the site's latest inline writes, stylesheets, input, focus and state. Never delete an unknown sheet by its text or its computed colors. If Safari prevents immediate restoration, mark recovery pending and explain reload or reopen. On regrant, evaluate current state afresh.

Native code supplies the versioned access result and remains the only purchase authority. The extension does not verify StoreKit transactions or assign an offline grace period.

Every renderer-owned HTTP(S) resource must use the receiver's loader. This includes same-origin images, external stylesheets, nested `@import` rules, and cache reads. The receiver checks frame eligibility and the resource grant before starting transport and before returning cached data. Requests omit credentials and reject redirects. The loader reads response bodies incrementally and refuses responses over 16 MiB before text or data-URL conversion. Unsupported schemes, denied resources, and oversized responses leave page-authored styling and requests intact.

When a resource grant changes, cancel reads for that origin. Remove generated output before releasing renderer caches and temporary URLs, then render again. This permission stays independent of appearance inheritance and the page's own requests.

### Access evidence wire

| Version | Evidence | Browser meaning |
| --- | --- | --- |
| 1 | `evidence.validUntil` is finite epoch-millisecond evidence. | Preserve the bounded-access behavior inside a correlated request. |
| 2 | `evidence.validity = { kind: "finite", validUntil: <epoch milliseconds> }` | Use the verified subscription or grace-period boundary inside a correlated request. |
| 2 | `evidence.validity = { kind: "nonExpiring" }` | Treat the eligible verified permanent purchase as having no scheduled expiry inside a correlated request. |
| 3 | `requestID` UUID plus the version 2 validity payload. | Accept only when the ID matches the latest outstanding native read. The current native producer emits this version. |

An unknown or refreshing result without usable verified evidence, a malformed validity value, or an unsupported wire version grants no rendering authority. A bridge failure may retain previously verified finite evidence only through its original expiry. Previously verified non-expiring evidence may remain usable after an unavailable or incomplete refresh while the account context is unchanged. A complete StoreKit read, verified revocation, loss of Family Sharing eligibility, or established context change retires the affected evidence. If another verified route remains active, the native result continues to grant access. Permanent access has no browser expiry timer and remains revocable.

Each native read uses a unique request UUID. The browser accepts a reply only when its ID matches the latest outstanding request, then applies revision and evidence checks. A bridge failure clears the pending ID and preserves only recognized finite evidence through its original expiry. Replies from earlier requests are ignored even when their revisions are higher; a fresh matching request is required to restore access. The native encoder emits version 3 with the request ID, while the browser keeps the version 1 finite and version 2 validity shapes inside that correlated envelope. The repository has no native message handler yet, so the request echo remains an integration requirement. A worker starts without access until it obtains a current native result.

A failed authoritative preference read or activation evaluation cannot create rendering authority; close the receiver, release its owned effects and cancel pending reads. Keep settings repair and recovery available. A confirmed inactive result has its own status. Configuration, the native sample, support and restoration remain available without rendering access. A successful native message does not prove that Safari restored an already-transformed page; test effect restoration separately. [Product-access contract](../adr/0005-commercial-feature-access.md)

A temporary tab override survives same-host reload, navigation, Back/Forward and ordinary suspension. Cross-host navigation, closure or explicit Restore clears it. New, duplicated and restored tabs start without an override. Partition temporary state by browser session, profile, private context and tab. Durable Pause Everywhere ends only on explicit resume. Evaluate Schedule in current local wall time, using the selected start weekday for overnight windows and inclusive start/exclusive end. Prevent equal endpoints, reject malformed stored intervals, and recompute after clock, zone, system appearance or resume events. Each evaluation carries a receiver-local generation so a fresh environmental decision can keep the committed preference revision and an older result cannot replace it. Mac shortcuts are Safari-scoped. Add to Dock support depends on its own capabilities. [Platform and scheduling policy](../adr/0004-capability-based-os-support.md)

Before an asynchronous preference result can affect a receiver, verify that it names the exact receiver, has a newer generation, and still matches the current top document and navigation. A stale result leaves the receiver, its effects and newer pending work alone. If the current authorized read is unavailable or malformed, close the receiver, release its effect and cancel its work. Recovery requires a fresh verified connection. Permission, access, pause, document and expiry changes continue to trigger their own teardown, and a newer generation can reevaluate the same committed revision under changed environmental conditions.
