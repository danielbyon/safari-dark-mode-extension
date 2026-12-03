# Issue #4 strict-CSP CSSOM experiment

## 1. Candidate

Stage A’s Safari restoration and denial checks passed before these changes. Its same-count CSSOM edit still showed the old transformed color. The governing worktree, baseline and policy pin are recorded with those observations. [Stage A evidence](restoration-followup.md#6-stage-a-safari-restoration-and-denial)

| Stage B artifact | SHA-256 |
| --- | --- |
| Patched Dark Reader UMD | `cb973311f6a8e6d18a5b47894f451b09f8dd84bfb3401f3ec05ef2dadafaf673` |
| [Stage B manifest](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/manifest.json) | `825795bb9025fc60f6f716b6b5bfb033d7ca63eb1deac056518368d8ca974f34` |
| Packaged tree, nine files | `50efde618bef158b0c4c7a9912eab3e4b3ccce261f1a4be53d5be1f7dff2fa38` |
| [CSSOM source patch](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/patches/cssom-probe.source.patch) | `2056a5d8708f7b6a955290bf569bb472d925776852201ca96155ee61888b877f` |
| [CSSOM generated bundle patch](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/vendor/patches/cssom-probe.bundle.patch) | `e8f2b64840f056d43a32ddfe0a8dd040f62bcec84635d8c52e44a79ac9f94f7d` |

The CSSOM source delta has 60 additions and six deletions across three upstream TypeScript files. The generated bundle delta has 52 additions and three deletions. Cumulatively, Stages A and B change six upstream TypeScript files with 403 additions and 221 deletions. Stage B keeps the original renderer version, pristine artifact, restoration patches and license. The direct popup message path and localhost host grant carry forward. The served fixture still returns `script-src 'self'`.

## 2. Host validation

Five CSSOM regressions failed against Stage A. They reproduced the stale color after a same-count edit and the stale override after rule deletion. They also cover batching, disable with pending work, and a later website wrapper. A forged hint test sends an unsupported image declaration alongside a change. The isolated refresh leaves that rule alone and makes zero fetch requests. [Archived CSSOM regressions](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/tests/cssom-notifications.test.mjs)

Rotom, a separate read-only Codex execution, verified the first Stage B package and all 45 untracked paths. It reproduced three defects in interim renderer `ae9e92b8…5f58cb`. A refresh could override its bounds by rendering an old import cache. A normal render could leave the hint snapshot stale. A page scheduler failure could make a successful CSSOM write throw and leave later hints pending. All three reproductions failed against the interim package. The corrected candidate uses the checked live rules, resets the snapshot on a normal render, and keeps notification failure separate from the site's native call. A fourth control confirms that the page can forge helper lifecycle signals and affect its own wrappers while the isolated renderer stays off. Rotom’s original report, `/tmp/issue4-stage-b-rotom.md`, was a nonportable host file. [Archived account of the host checks and reviews](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/docs/evidence/rendering-feasibility/cssom-qualification.md#2-host-validation)

The corrected macOS and clean Linux package checks passed all 68 tests. The upstream replay rebuilt the pristine UMD, Stage A UMD, and corrected Stage B UMD byte for byte. A separate package build matched the final UMD. The corrected Stage B package was staged on the recording host at `/tmp/issue4-stage-b-corrected-package.6lFIEttt/dist`. The Stage A build stayed in the original worktree’s `dist` directory. Both generated directories and the macOS, Linux and replay logs were host-local. The recorded log paths were `/tmp/issue4-stage-b-corrected-macos.txt`, `/tmp/issue4-stage-b-corrected-linux.txt` and `/tmp/issue4-stage-b-corrected-replay.txt`. [Archived replay method and UMD digests](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#renderer-provenance)

Porygon, another read-only Codex execution, verified the corrected package and the three fixes, and separately tested a forged stop signal while the renderer was enabled. That signal removed the page-world wrappers while the renderer stayed active. The regression suite now records that assertion and confirms a forged start can install page-world wrappers while rendering remains off. Both suites passed all 68 tests again. The final test and documentation changes leave the packaged bytes unchanged. The review and final test logs were also nonportable (`/tmp/issue4-stage-b-porygon.md`, `/tmp/issue4-stage-b-final-macos-tests.txt` and `/tmp/issue4-stage-b-final-linux.txt`).

## 3. Safari qualification

The owner confirmed installation of the exact Stage B bundle. The nine-file tree and renderer matched the hashes above, and the localhost fixture returned its original strict CSP header. The owner completed folder selection after the browser automation timed out. Safari registered a separate temporary extension with identifier ending in `9906AE4`. Safari’s Show in Finder opened the verified Stage B directory.

The owner separately confirmed lab activation and localhost access. Before opening the strict fixture, Safari showed Stage B active only in Safari Receiver Isolation Lab, with website access on localhost. The Stage A registration was off, and the lab toolbar exposed only Stage B.

On Safari 27.2 and macOS 27.2.1, the fresh strict fixture had one authored CSSOM rule and no renderer mode. The card was white, and the CSSOM target was `rgb(244, 244, 244)`. All four observed prototype methods were native. A run of 200 website declaration writes changed the target to the authored `rgb(245, 166, 35)` with no helper change hints. The authored color was then restored.

After the owner's manual Enable, the popup reported Dark Reader enabled, the card changed to `rgb(24, 26, 27)`, and both original site-owned nodes kept their identity. The four observed methods in the page world changed identity. Safari still reported blocking Dark Reader's inline script under the original CSP.

| Website operation while enabled | Rules | Computed result and first sampled frame |
| --- | --- | --- |
| Existing fixture button changes the authored color to orange | 1 → 1 | Immediately still `rgb(30, 33, 34)`. First sample at 1 ms reported `rgb(181, 116, 8)` and one hint. |
| Existing fixture button inserts the light-blue rule | 1 → 2 | Inserted target changed from transparent to `rgb(36, 39, 40)` at the 1 ms sample, with one hint. |
| Page deletes the inserted rule | 2 → 1 | Inserted target was transparent at the 11 ms sample, with one hint. |
| Page changes one declaration 200 times in one task | 1 → 1 | One hint. Final authored light blue computed to `rgb(36, 39, 40)` at the 1 ms sample. |
| Page removes the background declaration | 1 → 1 | The target was transparent at the 1 ms sample, with one hint. The older orange override did not survive. |

The browser clock had millisecond resolution. These are elapsed times to the first computed-style sample, rather than paint timings or latency bounds. Five paired measurements of 5,000 writes each took 0–1 ms per batch for both the native and wrapped calls on this fixture. That was below the measurement's ability to resolve added CPU cost. After this burst, the hint counter increased once over 11.6 seconds. This checks idle hint activity. Dark Reader's pre-existing stylesheet checks and whole-process CPU were outside that measurement.

Before manual Disable, the page restored its authored orange rule, installed its own `insertRule` wrapper around the captured helper, and used the fixture button to update the stylesheet and metadata. After Disable, the card returned to white, renderer mode cleared, and the CSSOM target matched the authored orange. Both original site-owned nodes retained their identity. The latest stylesheet kept both authored rules, the metadata and theme color stayed at `site-authored-updated` and `#ffd8a8`, and the added paragraph stayed visible.

Disable preserved the website’s replacement `insertRule` by identity and restored the three unchanged prototype methods. The retained website wrapper successfully inserted another rule at index 1 while off. The page used the authored light blue and emitted zero hints, even though the website wrapper still held a reference to the retired helper.

The ungranted-host control at `http://127.0.0.1:4173/fixture-csp.html` kept all four native methods. Dispatching the helper’s start event with a page-authored mode attribute did not install wrappers. After removing the test attribute, the CSSOM button changed the target to its authored orange, renderer mode was absent, and no renderer sync styles appeared. This exercised the same fixture outside Stage B's localhost grant.

The owner's second manual Enable reused the same localhost document and its retained website wrapper. Inserting through the wrapper returned rule index 1 and increased the sheet rule count from one to two. Exactly one hint arrived, and the inserted target computed to `rgb(36, 39, 40)` at the first 5 ms sample. The existing orange target was still transformed. After the second Disable, both rules kept their authored colors, both original site-owned nodes kept their identity, and renderer sync style count was zero. Safari again preserved the website replacement and restored the other three methods.

A bounded page trace ran for eight seconds and ended before the second Disable. It collected 356 hints across the write frames. Since it did not overlap Disable, it cannot establish that pending work was cancelled.

A deterministic Safari control used Web Inspector to hold just the next CSSOM refresh callback in the Stage B isolated world. After another manual Enable, the fixture’s Update button changed the CSSOM target from authored orange to light blue. The page sent one hint, and the first frame still had the old transformed orange while the callback was held. The owner then manually disabled rendering. The isolated script recorded one scheduled callback and one cancellation. Invoking the retained callback through the inspector after Disable left the renderer off, added zero sync styles, and preserved the authored light blue. The website’s wrapper also stayed in place. Both scheduler functions were restored by identity, and a fresh fixture load removed the temporary page listeners. The installed extension and fixture server files were left intact.

Stage B passed the Safari checks for this fixture. Safari loaded the declarative helper with the original CSP. The computed results and inspector evidence distinguish that helper from the blocked upstream inline proxy. The measurements cover small-fixture responsiveness and hint activity. They do not resolve whole-process CPU overhead or establish behavior on other Safari versions or stylesheet types.

Host tests share a JavaScript world. They cannot establish Safari’s declarative injection, event delivery across worlds, computed colors, and runtime overhead. The experiment observes the four CSSOM methods documented in the [archived probe README](https://github.com/danielbyon/safari-dark-mode-extension/blob/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer/README.md#additional-fixture-controls) on the one inline color sheet. Other mutation APIs, imported rules, and constructable stylesheets are outside this experiment. The later WordPress change is recorded in [Stage C](native-dark-qualification.md). General CSSOM and adopted-sheet refresh remain with [native-dark and stylesheet implementation (#16)](https://github.com/danielbyon/safari-dark-mode-extension/issues/16).
