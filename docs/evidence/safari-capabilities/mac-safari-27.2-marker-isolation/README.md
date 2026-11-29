# Mac Safari marker isolation and worker replacement

Safari 27.2 on macOS 27.2.1 ran the five-file MV3 marker from `17bf01b`. The investigation started at `be67480`. The first observation contains the full revisions and SHA-256 fingerprints. Only the two loopback fixtures were exercised. Safari activated Personal before the lab profile was enabled. Both profiles were enabled at the zero-grant checkpoint. Private Browsing was off. After the zero-grant check, Safari’s native Allow for One Day control granted the reference host access. The top host was set to Deny for the negative control. [Measurements](observations.jsonl)

## 1. Two light documents

Document A used the ordinary page. B used the same fixture at a different path on the same origin. Each kept its own page log and document clock. Both started with light site colors and zero adopted sheets under Deny. After the operator compared Deny and Allow from the reference host, both showed the marker with one adopted sheet. The lab worker inspector stayed open through both dark/light cycles and the paused reload.

| A’s site switch | A | B, whose site stayed light |
|---|---|---|
| First switch to dark | Local report dark, popup `native-dark`, site colors, zero sheets | Only local report light, popup `native-dark`, site colors, zero sheets |
| First return to light | Popup active, marker colors, one sheet | Popup active, site colors, zero sheets |
| Switch to dark after A reloaded and B reconnected | Local report dark, popup `native-dark`, site colors, zero sheets | Local report light, popup active, marker colors, one sheet |
| Second return to light | Popup active, marker colors, one sheet | Popup active, marker colors, one sheet |

The first cycle failed tab isolation. Both content traces recorded disabled revisions 19 and 20. The worker’s retained history identifies tab 3, document 10 (B), as the owner of enabled revisions 26 and 28. A’s content trace recorded accepting both. B’s latest accepted revision at its recovery sample was 22, disabled. Thus a fresh popup reporting an active background decision was insufficient to establish what its page rendered. The retained worker history starts too late to assign the first dark popup to a specific worker document. The precise transport or connection behavior that delivered shared revisions remains unresolved.

Before the second switch, A2 and B both showed marker colors with one adopted sheet. A conditional Web Inspector breakpoint logged the actual editor tab and the worker’s document table at publication. A2 bound to tab 2, document 11. B bound to tab 3, document 12. At B’s popup publication, W1 held revision 42 (native dark) for A2 and revision 39 (active) for B. The isolated-world traces recorded those same revisions. Each page was sampled separately while A2 remained dark. B retained its original page log across reconnection. This repeat establishes independent operation for that connection state.

## 2. Pause, grants and worker lifetime

1. Before reloading A, the popup reported paused with both grants true and a qualified top-host Allow. A’s marker was absent. The same-URL replacement A2 had a new document clock, its own first-script sample and light site colors. Its popup still reported paused with the same grants and proof. Clearing pause restored the marker. This measures the settled replacement state. First paint and a possible intermediate application remain unmeasured.
2. Before the worker inspector closed, W1 had permission epoch 2, qualified top-host proof and pause enabled. Subsequent popup attempts showed a disconnected background in both tabs. A fresh page showed light site colors and zero adopted sheets. When the popup next returned state, both grants read true, Pause was checked and calibration was empty. The new worker W2 had epoch 0 and no registered top document. After another fixture reload, W2 registered a light document and returned `permission` at revision 1.
3. Worker identity changed during the observed loss of calibration. Safari’s top-host setting still read Allow. Its reference-host settings row read Ask after the earlier one-day grant, while the runtime reported that grant true. Closing an attached inspector preceded this transition. The idle timeout, the cause of the transient disconnect and the worker identity in the earlier paired-CSP run remain unknown.

## 3. Reading the observations

Page samples record the current computed root foreground and background and the adopted-sheet count. The ordinary site starts with zero adopted sheets. Content traces come from the isolated world in each document. Native reports use document-relative milliseconds. Accepted decision tuples contain milliseconds, revision, enabled and local generation. Removal tuples contain milliseconds, the removed marker’s revision and remaining owned sheets. Worker document tuples contain the fixture label, tab alias, document alias, native report, input revision, decision revision and reason. Aliases and revisions are local to a worker. Browser identifiers have been omitted.

The second-cycle local timestamps refer to earlier entries retained by each page when its trace was read. On A2, the dark report at 188593 ms preceded accepted revisions 41 and 42 at 188595 and 197184 ms. On B, the last light report came at 666058 ms after B’s own navigation. B subsequently accepted revision 39 at 832781 ms. The worker and content records can be joined by revision within W1. The gap on B measures elapsed time since its last local report. Delivery latency remains unmeasured.

## 4. Live withdrawal and regrant

The same five-file marker measured top-host revocation on an ordinary light page. With pause off and a qualified grant, the root showed marker colors and one adopted sheet. The owner changed only the top host from Allow to Deny. Before any reload, the first page sample showed the original site colors and zero adopted sheets. The fixture's confirmation button advanced from 0 to 1. A fragment navigation preserved the same document and site colors. [Grant and appearance measurements](grant-withdrawal.jsonl)

A subsequent reload under Deny created a new document with zero adopted sheets. Restoring Allow brought the marker colors and one sheet to that replacement before any further manual reload. W2 published top-grant epochs 4, 5 and 6 across Allow, Deny and Allow. The reference popup reported the top grant false during Deny while its own grant stayed true. The old qualified calibration remained visible throughout the sampled transition.

The page samples establish settled disappearance and recovery. The interval between the grant change and sheet removal, the exact teardown path, child-frame behavior and renderer-owned work in flight remain unmeasured.

## 5. Tab override lifetime

The fixture’s default already rendered the marker. To observe the override directly, the operator compared the worker’s editor state before and after selecting **Enable for this tab**. The first attempt reached a Safari connection-error page during reload. The operator restarted the loopback server, checked the served page against its recorded hash, and set the override again. The following results come from the served trial. [Worker readbacks, interrupted trial and cleanup](tab-override.jsonl)

| Operation in the lab | Worker W2 readback |
|---|---|
| Enable in the original tab | Tab alias 4 held `on` at revision 48. |
| Push a path, replace the path, change the fragment, reload the same URL | Alias 4 retained `on` at revisions 50, 52, 54 and 55. |
| Duplicate the tab | The duplicate had alias 5 and a null override at revision 56. The original still held `on`. Both popups reported active. |
| Go back and forward on the original host | Alias 4 retained `on` at revisions 59 and 61. |
| Visit the reference host and go back | The override was null on the reference host and remained null on return. The probe assigned new tab aliases in the same Safari tab. |

W2 stayed at permission epoch 6 with pause off and the top role qualified. These samples measure the stored override visible to the editor. The effect of overriding an opposing saved rule, explicit restore, closed-tab restoration and session recovery still need controls. A changed probe document alias alone cannot distinguish a replaced page from a new content connection.

After the worker inspector closed, two ordinary echo attempts yielded no worker identity. The popup reported a disconnected background, including after a fixture reload. This left the starting identity for an uninspected idle interval unknown.

Safari showed Ask for both fixture hosts before uninstall. The marker disappeared from Extensions, both loopback listeners closed, and the disposable profile disappeared from Profiles after the owner confirmed deletion. Allow unsigned extensions read on after uninstall and off after profile cleanup. The operator made no cleanup toggle.
