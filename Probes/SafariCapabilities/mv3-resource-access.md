# MV3 packaged module visibility

The shipping Safari 27.2 runs on `c1c29d7` resolved both extension URLs. The inert module and the audited UMD each failed to import on ordinary and strict pages, before either produced an evaluation signal. WebKit checks the requesting frame’s URL and the requested extension file against the manifest. Other failures can produce the same permission error. This makes a missing resource declaration a testable explanation. [Capability matrix](../../docs/plans/safari-capability-matrix.md) · [WebKit scheme handler](https://github.com/WebKit/WebKit/blob/5e62f67e97ebccc9da92e1ab166cfe640767dea4/Source/WebKit/UIProcess/Extensions/Cocoa/WebExtensionURLSchemeHandlerCocoa.mm) · [WebKit resource matching](https://github.com/WebKit/WebKit/blob/5e62f67e97ebccc9da92e1ab166cfe640767dea4/Source/WebKit/UIProcess/Extensions/WebExtension.cpp)

## 1. The one manifest change

The negative package is the existing MV3 dynamic build. The control-access package adds this top-level member. The manifest name, host and API permissions, content script, popup, library, loader and all other staged files match the negative package.

```json
"web_accessible_resources": [
  {
    "resources": ["packaged-control.mjs"],
    "matches": ["http://127.0.0.1/*"]
  }
]
```

This lets code in matching pages request one file if it knows the extension resource URL. The match covers **every path and port** on HTTP `127.0.0.1`, including the resource fixture and any unrelated service on that address. It excludes HTTPS, `localhost`, IPv6 loopback and other hosts. A matching page could copy the module or use a successful load as evidence of installation. The module only exports its evaluating realm’s global object. A page importing its own copy gets its own realm. A successful import in the extension content world can therefore be checked against that world’s `globalThis`. [Apple’s MV3 resource declaration example](https://developer.apple.com/videos/play/wwdc2022/10099/?time=308)

Resource visibility controls what page code can request. Website grants control what the extension can do on a site. Pause, revocation, and the probe’s exact-origin eligibility checks guard the extension’s work. They do not withdraw a manifest declaration or revoke a copy of bytes already obtained by a page. The audited UMD remains undeclared in both packages. No MV2 resource declaration is proposed. Its file list lacks the per-site match in the MV3 declaration. [Safari website permissions](https://developer.apple.com/documentation/safariservices/managing-safari-web-extension-permissions) · [Apple’s comparison of manifest versions](https://developer.apple.com/videos/play/wwdc2022/10099/)

## 2. Reproduce the pair without installing it

From this directory, use the lockfile and the four fixture origins from the independent run. These commands build packages locally. They do not open Safari.

```sh
export SAFARI_PROBE_ORIGINS='{"top":"http://127.0.0.1:56712","frame":"http://localhost:56712","resource":"http://127.0.0.1:56713","denied":"http://localhost:56713"}'
npm run build
npm run build:control-access
npm run package:control-access
```

| Staged extension directory under `.build/` | Resource-set SHA-256 for these origins |
|---|---|
| `mv3/extension` | `4c644c636a0006f65fca77e2cf404f7499917bb78507f4d49a08cf1afe5ad1b2` |
| `mv3-control-access/extension` | `344e6c415f90ac93f1520df2d7746cf0de64096be8e6ebc216ab8af8dd5889dd` |

The staging test compares the entire manifest and all other file hashes. The wrapper verifier checks the declaration and packaged bytes. Both builds retain the audited UMD digest `6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937`. Different fixture ports change compiled bytes and require fresh receipts.

## 3. Owner decision and bounded Mac run

Request approval to expose this one module to the match above and compare these two packages in shipping Mac Safari. The existing candidate selector in **both** arms also requests the undeclared UMD. If Safari unexpectedly admits it, its evaluation can change messaging even after eligibility expires. On a still-current eligible document the probe can also register and publicly enable it before the operator sees the trace. Confirm that the owner accepts these possible effects on the disposable fixture documents before selecting the candidate. Approval limited to inert execution leaves this comparison pending. Use independent temporary installs and disposable fixture profiles. Use only the two synthetic hosts for website grants. Before granting access, compare the complete active-profile list with this run’s approval. The lab must be active. Personal may also be active if the approval covers it. Keep grants empty if any other profile is active. Keep the global website default at Ask. Leave the unsigned-extension preference untouched during cleanup.

1. Verify the resource receipts and installed Safari version. Safari labels both packages “Safari Capabilities MV3 Dynamic.” Select the exact staged directory in the table, record its digest, and confirm the first installation is gone before adding the second. Reuse the matching ordinary and strict light fixtures, their extension-off colors, and the same background inspector condition. Verify current fixture bytes and strict response headers. Use the existing top-host Deny/Allow calibration with the localhost control. Confirm a denied ordinary page retains site colors, then confirm a current eligible decision on a fresh allowed document.
2. On each package, select the candidate through the existing popup. This runs the existing independent control and UMD import attempts. Read the diagnostic accessor in the isolated content world. On one ordinary and one strict fixture, record the decision, pre-import caller return/receiver/echo, then each asset’s URL, import, evaluation and world evidence. Keep error classes only. Replace a disconnected document with a fresh connected one and label the retry.
3. For the negative, verify the historical rejection still reproduces. For the treatment, require the control’s `import/resolved`, `evaluation/completed` and `world/present`. Record each fixture separately. The undeclared UMD remains an internal negative. If Safari admits it in either arm, record the reached stages and stop the comparison. A disconnected document, missing decision, changed negative or unresolved world check cannot establish the declaration’s effect.
4. Restore the fixture grants to Ask, remove both installs and profiles, stop the fixture listeners and record the unsigned-extension readback. Export only categorical stages, matching receipts, fixture measurements and restoration. Exclude extension URLs and browser identifiers.

If the control succeeds under matched conditions and the undeclared UMD still fails, prepare a **separate** MV3 package preserving the control entry and changing its resource list to `["packaged-control.mjs", "darkreader.js"]` under the same match. This would also let matching pages obtain the full audited UMD. Preparation alone would not qualify that package for installation. Before dispatching a declared UMD, establish that navigation or eligibility loss while an import is pending cannot let it evaluate in a stale or ineligible document. The current loader checks again before registration, after evaluation has already happened. Keep the UMD run gated on an enforceable evaluation-time check and separate owner authorization. If the control fails, retain the negative and investigate the browser-managed alternative. The separate [managed script and CSS assessment](managed-injection-controls.md) describes the document-targeting and restoration checks.
