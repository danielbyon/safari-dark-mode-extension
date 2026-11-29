# Mac Safari marker measurement

This trial measures computed colors and sheet ownership in a disposable regular Safari profile. One MV3 package supplies both the constructed marker and the inline reference. The fixture samples the document from the page; the extension independently records its decisions, writes and removals. The [remaining acceptance matrix](../../docs/plans/issue-3-remaining-acceptance.md) lists the other obligations.

## 1. Identify the package and fixture

From this probe directory with the locked dependencies installed, run:

```sh
export SAFARI_PROBE_ORIGINS='{"top":"http://127.0.0.1:56712","frame":"http://localhost:56712","resource":"http://127.0.0.1:56713","denied":"http://localhost:56713"}'
npm run package:marker-only
```

Compare `.build/mv3-marker-only/resources.sha256.json` with the receipt for the candidate. Select `.build/mv3-marker-only/extension` in Safari's temporary-extension chooser. That directory contains `manifest.json` at its root. Start the loopback fixture with `npm run fixtures` in the same environment for the browser measurement.

Use the same four loopback origins for the package and server. The top and frame listeners use port 56712. The resource and denied roles use port 56713. The roles resolve to 127.0.0.1 and localhost respectively. Safari's website grant may apply across ports. The probe independently checks its configured origins. Keep website access at Ask for unrelated hosts.

Record the Safari and OS build, the verified package fingerprint, hashes of the served HTML, script and site CSS, and the strict response's CSP header. Compare fresh top-level documents at `/page.html?theme=light&inventory=1` and the same path with `&csp=strict`. Add `&marker=inline` to either for the inline reference. Ordinary and strict HTML bodies must match within each arm. Keep the fixture's CSP intact.

| Measurement input | SHA-256 |
|---|---|
| Five packaged extension resources, sorted filename/digest receipt | `7a73c023dad4ab0cf04bb0ea7c32cfd8dc6bbe62435d75d0eebd4261d424b17c` |
| Archive, manifest at its root (19,458 bytes) | `a7f4176dc26cd3b7ef2a7b62c058cbd2f0b95788f4e2efd722916d64b66b52c9` |
| Inventory HTML, all four arms | `4fcc2d0f1aa69026bdc3fab5c3ffc72776a42e8e3dc1caf1b7e6dafe716de1ec` |
| Site inventory script | `ea01d354460a4c0fb5c4512310a30167be6366e6d604c3e1505ac1724cb9296b` |
| Light root stylesheet | `e1f4c1638175eff7f3f9dcd387c317a9963788a2bd79a903ea38157a32be6eac` |
| Strict response CSP value | `5704f85f392cc79e7391ab258224b353721c8eaca4345a6b6c431420ccb283c4` |

## 2. Compare the controls

1. Use the lab window. Record the profile activation state and zero initial grants. The earlier temporary Personal activation remains in the [run history](../../docs/evidence/safari-capabilities/mac-safari-27.2-3ccc7da/observations.jsonl). Work only on fixture tabs. Record extension-off root colors and the site swatch in ordinary and strict documents.
2. Load the verified extension directory. After installation and before any grant, recheck activation for every profile and the initial website rows. Confirm the disposable profile is active. The owner permits Personal activation during this fixture-only run. Leave its windows and website grants alone. Grant the localhost reference host only, and open its fixture in a reference tab. Set the top host (127.0.0.1) to Deny. Verify the selected website row and capture the denied top page's colors. If it has no content context, record that separately. In the **reference tab** popup choose the **top** fixture role and **Compare Deny**. Expect observed false. Set the top host to Allow, verify the selected row again, return to the same reference tab and choose **Compare Allow** for **top**. Expect observed true and qualified true. Repeat both comparisons if the background restarts. Discard conclusions that rely on an unqualified grant.
3. Open a fresh **top-host** fixture tab for each positive arm. In that tab select **Pause everywhere** and **Enable for this tab**. Record appearance, unpause, wait for the current decision and settled styles, then record again. The light root must start at foreground `rgb(24, 35, 50)`, background `rgb(250, 250, 250)`. A working marker changes both to `rgb(224, 244, 255)` and `rgb(24, 26, 27)`. An inline node or an adopted sheet alone proves only insertion. On each inline arm pause again, record settled root colors and the style-element count, and verify removal of the node. If CSP refused the rule, unchanged colors and successful node removal are separate observations. Preserve console CSP classifications separately.
4. On each constructed arm, verify the site's original A and B, then the added M by reference. Choose **Add C and reorder**. The site must report `[B,M,C,A]`. B initially makes the swatch green (`#26734d`); A now makes it blue (`#184674`) and C supplies its background (`#f5db91`). Pause and choose **Record appearance and sheets** twice. Before reloading, read `safariProbeObservations()` in the extension content world. Capture the two `marker-removal` rows, matched by generation and revision, with pass 1 changing membership from 1 to 0 and pass 2 from 0 to 0. Pair those rows with the page samples to verify the order `[B,C,A]`, both site swatch colors, and the restored root colors. A replacement sheet reported as “other” cannot establish identity. In the inline arm, the adoption list contains site sheets only.
5. In a fresh eligible constructed document, choose **Switch site to a new dark sheet**. Record the later native-dark report, marker removal and the site's dark root. If the extension has already observed the change it must reject an older enabled decision. Browser-side revocation still depends on delivery. Record elapsed observation time rather than treating polling as immediate. Reload the same URL while paused and check the new document's baseline and site sheets. Deterministic replay covers obsolete delivery; a reload alone cannot prove Safari delivered a stale message.

If the ordinary positive control fails, capture the first failing phase. Withhold strict-CSP and restoration conclusions that need that control. Stop on unintended host access, writes outside the trial, or loss of fixture identity. Retain only sanitized phase, color, order and membership records. Restore the fixture grants and remove the temporary extension and lab profile. Stop only the fixture listeners started for the run. Leave the unsigned-extension preference as the owner directed.

## 3. Observed on Mac Safari 27.2 at `17bf01b`

After calibration was lost, the operator repeated Deny and Allow with the reference tab in front and the service worker inspector open. Only ordinary constructed received **Enable for this tab**. The three other tabs read active after unpause. Both constructed pages changed and restored the root colors, retained `[B,C,A]` after pause and kept the reordered swatch blue on gold. Ordinary inline changed and restored both colors. Strict inline retained the light colors despite the style element appearing and later disappearing. The strict inline console reported `inline-style-refused` under `style-src`.

The operator verified two removal passes on the same handle in the isolated extension world. Ordinary used revision 40 and strict used revision 42, both at generation 1. In each, the first pass removed the one occurrence and the second found zero. Reloading the same ordinary URL produced a fresh light document with `[A,B]`. Pause was checked, both grants read true and the popup reported `permission` while awaiting calibration. The reload leaves the independent effect of pause unresolved.

In the fifth document, ordinary constructed, the site added D and set its light stylesheet media to `not all` in the same click. It settled at `[A,B,D]` with a dark root. Two other light-fixture popups briefly showed `native-dark` on return for an unresolved reason. Both fixture grants were reread at Ask. The operator confirmed uninstall and verified that the temporary marker was absent. **Allow unsigned extensions** read on after uninstall and off during profile cleanup. The operator made no cleanup toggle. The cause is unknown. The fixture server stopped, and independent checks confirmed both listeners closed. Safari’s Profiles list confirmed deletion of the disposable lab profile. [Revision-bound measurements](../../docs/evidence/safari-capabilities/mac-safari-27.2-17bf01b/observations.jsonl)

## Receiver-isolation repeat

Each document keeps its registration across reconnects and chooses a fresh nonce for each port. The worker sends a challenge addressed to that port. It checks the ordinary registration message against the port’s browser-provided sender and nonce before accepting the ready signal. Decisions, reports and responses carry the resulting binding. Permission still comes from Safari. A privileged candidate read also requires a browser document ID that matches the navigation commit. The marker can run without that ID.

For a receiver-protocol change, record the new source commit and five-file package digest before loading the extension. Section 3 records the CSP results for the earlier package. Use a fresh disposable regular profile and the ordinary light fixtures at `/page.html?theme=light` and `/next/page.html?theme=light` on the top host. Record profile activation with zero grants. From the reference host, compare top-host Deny and Allow against Safari’s selected settings.

1. With both documents connected to one inspected worker, record each fresh popup’s bound tab and top-document alias, the worker’s published revision, the receiving document’s accepted revision and local native-dark report. Check both computed root colors and the number of adopted sheets. Both light documents must display the marker before the switch.
2. Switch only A to dark. A must show the site’s dark colors with zero marker sheets. B must retain its original light report, current enabled decision and marker colors with one sheet. Return A to light and require the marker on both documents. Read each popup from its own foreground fixture. Compare revisions within the same worker.
3. Record any receiver rejection by message kind and reason. Keep registration values, connection values, worker identifiers and browser tab identifiers out of exports. A rejected delivery alone cannot establish its transport cause. A missing registration or disconnected background makes the dependent measurement inconclusive.
4. Return the fixture settings to Ask, remove the temporary extension and disposable profile, and stop the loopback listeners. Record the final unsigned-extension setting. This repeat covers document isolation. Natural wake-up, preview qualification and renderer behavior have separate controls.
