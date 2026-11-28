# Private, deferred Dark Reader initialization

## 1. What the experiment can establish

This offline experiment asks whether esbuild can put the audited Dark Reader 4.9.135 API in a content-world bundle and delay the library factory until a current eligibility check. Safari may load or parse the first-party bundle as soon as the content script starts. The measurement concerns entry into the library factory and its observable effects.

The published UMD tests for CommonJS first. With esbuild's private CommonJS module, the factory writes to the module's exports. With classic global registration, the UMD assigns an object to `globalThis.DarkReader` before calling its factory. Inspecting that global alone would miss private initialization. The public API and its effects must be sampled through the returned exports. [Audited API entry](https://github.com/darkreader/darkreader/blob/16315ce11428af9350d8924cea09c4066725709d/src/api/index.ts)

### Reproduction and fingerprints

From `Probes/SafariCapabilities` with the locked dependencies installed, run `node scripts/compare-deferred.mjs` to print the per-case counts, caller and receiver observations. Run `node --test tests/deferred.test.mjs` for the deterministic assertions. Neither command stages a Safari extension. Two independent runs using Node 24.22.3 and esbuild 0.28.2 produced the same bundle and result JSON. [Machine-readable evidence](../../docs/evidence/safari-capabilities/loading-controls/private-deferred.jsonl)

| Artifact | SHA-256 |
|---|---|
| Audited compiler input, 362,234 bytes | `6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937` |
| Original MIT license, 1,095 bytes | `f0a5f835174494f8981b2cbb1a34054d4f887a5c865318650d6a17afe1c7850e` |
| Generated content IIFE, 358,805 bytes | `77d5921a0b1dd1a7de6fe160fe2d47a457f2f64f66542b4ded486c99402ddf1d` |
| Complete comparison output | `fb0185057f7e588b4745233cd3512d47f39574a1059d6503626e715d8ab4be9b` |

The cached npm tarball matched the lockfile’s SHA-512 integrity. Its UMD and license matched the installed files byte for byte. The adapter passes the verified source buffer to esbuild’s CommonJS loader. The generated script has no external module import and no dynamic import, eval or Function constructor call. The extension manifests and existing package variants are unchanged. Keep the original license with the generated script.

### Measured behavior

The offline runner executes the bundled content script on a synthetic port in a Node VM. V8 function counters identify entry into the factory without inserting instrumentation in the audited bytes. The VM disables string and WebAssembly code generation. The generated output has a single private factory call immediately after the final local check. The ordinary messaging call precedes that check and can synchronously invalidate the decision. Its Promise may settle later.

| Condition | Observed result |
|---|---|
| No authorization, obsolete input, or revocation delivered before the final check | No factory entry, registration or public enable. The original messaging methods remain in place. |
| Local URL, a native-dark declaration in an already captured sheet, or system appearance changed, or the port disconnected | The final check prevented initialization. |
| An additional site sheet declares dark after the initial stylesheet inventory | The detector continued to read its original inventory. The factory ran and the fallback enabled. This fixture cannot claim current native eligibility for newly added sheets. |
| Current, eligible document | The factory ran once, supplied private API exports and replaced the synthetic runtime’s send and listener methods. Public enable reported enabled and created a fallback style while the document lacked a head. Disable reported disabled and removed the fallback. |
| Revoked in the simulated browser, notice withheld from the content world | Initialization and fallback enable still occurred. Delivering the revocation removed the fallback. |
| Decision expired after initialization | Expiry before registration prevented the fetch hook and enable. Expiry after registration but before apply prevented enable. The messaging replacements had already occurred in both cases. |

The public-enable boundary has a separate timing issue. In the synthetic port, delivering denial synchronously from the `candidate-enable-attempt` trace let the older apply return from that trace and call public enable after the disable. The final state had the fallback style and an extra observer. Safari has no measured timing result for that reentrant delivery. Full public enable stays outside the proposed browser experiment.

In the eligible run each ordinary call reached one synthetic receiver. The caller received a Promise and an echo before initialization. After initialization and after public disable it received `undefined`, with no caller-visible reply. Disabling the renderer did not restore those runtime methods. The harness uses a shared runtime object and a fixed null document head. Safari runtime aliasing, headed rendering, actual pixels and browser-side permission delivery remain unmeasured.

## 2. Boundaries on a browser run

A synchronous call can close the gap between a **locally current** decision and factory entry. Safari can revoke access in another process before the content world receives a notification. A final local check cannot attest to Safari's grant at that instant. Revocation delivered after initialization can prevent subsequent work, but cannot undo initialization effects already visible to other code in the same world.

The audited distribution's full rendering path constructs a script element, appends the serialized stylesheet proxy to it, inserts it in the document head, then removes the element. Both proxy feature flags are passed to that script after it has been created. Setting them to false still reaches the insertion. At document start with no head, public enable can install a fallback style and wait for the head to appear. A VM that calls disable before that transition cannot establish that headed enable stays isolated. The browser experiment below excludes live public enable and any implementation that automatically calls it. No change to website CSP or the upstream UMD is proposed. [Audited dynamic engine](https://github.com/darkreader/darkreader/blob/16315ce11428af9350d8924cea09c4066725709d/src/inject/dynamic-theme/index.ts) · [HTML script preparation](https://html.spec.whatwg.org/multipage/scripting.html#prepare-the-script-element)

## 3. Proposed shipping Safari experiment, subject to separate owner authorization

1. **Environment and exposure.** Use one temporary MV3 installation in a new regular Mac lab profile. Build and review a measurement-only content entry that cannot reach public enable. For the initialization arm, require a fail-closed check if the document’s site stylesheet inventory has changed since the eligibility sample. Qualify that check offline before including this arm. The current VM bundle is evidence only. Verify the entry and record the package digest before selection. Use `http://127.0.0.1:56712` for the top fixture and `http://localhost:56712` for calibration, with the existing secondary fixture listener on 56713. Verify the ports are available and record the served bytes and CSP headers. For an initial marker-only run, omit the private UMD entirely. The proposed manifest adds no web-accessible resources or host permissions. The background still authorizes each document and frame. Verify the approved activation list before granting either fixture host. Keep the global website default at Ask.
2. **Marker before candidate initialization.** Use fresh ordinary and strict light documents and paired extension-off and top-host Deny controls. Preserve the existing CSP. Compare the existing inline marker and the document-owned constructed sheet in separate settled measurements. Record root foreground, background and scheme before adoption, during adoption and after removal. Have the fixture retain its own sheet and add or reorder another while the marker is active. Verify that both site sheets, their relative order and their effect survive removal. On a reload, use the new document’s own baseline. A rule in a sheet or a successful assignment alone cannot qualify rendering. [Ownership and CSP controls](constructable-marker.md)
3. **Private initialization only.** Use a fresh eligible fixture document independent of the marker measurement. Keep the background inspector condition fixed. Compare a known Deny and Allow through the existing localhost calibration popup. On a fresh Deny, first record whether an isolated context can be inspected. Record an absent counter or context as unmeasured. In a context observed continuously from startup, require zero entries when denial, local invalidation or disconnect precedes the first factory call. If initialization already happened, record any additional entries or work separately. On an authorized ordinary and strict document, capture the normal caller return, receiver count and echo, then the final local decision, factory entry count, private API shape, global registration status and messaging after initialization. Do not dispatch public enable. End the document after capturing the init-only result. Retain the distinction between an observed invalidation and a still-undelivered Safari permission change.
4. **Stop and restoration.** Stop on an unexpected factory entry, exposed resource, headed rendering or page-script insertion, changed fixture CSP, or removal of a site-owned sheet. Capture only categorical probe events and synthetic fixture readings. Restore the two fixture grants to Ask, remove the temporary extension and disposable profile, stop the owned listeners and read back the unsigned-loading preference. Leave that preference untouched during cleanup. Record incomplete readbacks as such.

Authorization would cover this fixture-only marker and private-init measurement, including the fact that initialization may change messaging for the lifetime of a disposable document. The separate UMD-access build stays uninstalled. Public rendering, post-enable teardown on a headed page, privileged resources and platform support remain open.

## 4. Disputed review from the preceding candidate

Cubic reported P2 at `scripts/verify-wrapper.mjs:11` on `1ad169df68d395a5c714120a7b1418cf216ab534`. Cubic wrote the following.

> Infer build mode from variant-name exceptions
>
> The verifier reconstructs build mode from suffixes and separately special-cases resource-access variants, duplicating the build script’s mode model and making new variants easy to misclassify. Pass an explicit mode or share a canonical variant description so resource declarations, receipt expectations, and manifest checks derive from the same model.

The author disputed the finding. The two previous reviewers cleared the final tree’s packaging tamper cases. Neither issued a verdict on this specific Cubic text. A separate non-authoring reviewer, Noctowl, inspected the pinned builder, packaging caller and verifier for this adjudication:

> Cubic correctly identifies duplicated rules. The packaging caller enumerates six supported variants and passes the selected name to the verifier. The builder records **loader mode** in the receipt, so `dynamic` is correct for both access variants. The verifier independently checks that mode, the exact resource declarations for each access variant, and content-script order. I found no supported variant it misclassifies.

Noctowl recommends declining the P2 on that pin and retaining maintenance drift as the residual concern. The earlier author's claim that all unknown names fail was too broad. The caller bounds supported variants, while the verifier’s ordinary branch derives the expected name from `manifest_version`. ChatGPT declined the P2 after reviewing the disposition. Duplicated build-mode classification remains a maintenance advisory. No packaging refactor was requested. [Pinned verifier](https://github.com/danielbyon/safari-dark-mode-extension/blob/1ad169df68d395a5c714120a7b1418cf216ab534/Probes/SafariCapabilities/scripts/verify-wrapper.mjs#L11) · [Pinned packaging caller](https://github.com/danielbyon/safari-dark-mode-extension/blob/1ad169df68d395a5c714120a7b1418cf216ab534/Probes/SafariCapabilities/scripts/package-macos-ios.sh#L8)
