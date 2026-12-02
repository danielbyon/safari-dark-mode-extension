# Issue #4 native-dark correction

## 1. Candidate

The experimental Dark Reader API no longer invokes the WordPress conflict handler. That handler removed the site’s native class and attribute immediately, then removed them again if the site restored them. The source patch leaves the upstream extension entry point’s call in place. The API can render an explicit preview while the website’s own dark theme remains active. The probe adds no new logic to resolve that overlap.

The exact worktree, baseline `55a66648b0777bf2459c7f9c3b65bae1478410ab` and [pinned policy](https://github.com/danielbyon/development-process/blob/a536fa90a473c346ac5df8b12125a6d2e877ee78/docs/PROCESS.md) carry forward from Stages A and B.

| Stage C artifact | SHA-256 |
| --- | --- |
| Patched Dark Reader UMD | `8aa65305c4622f401acb60d3d42228f6659eb66e570e5997ead233d58a930906` |
| Manifest | `825795bb9025fc60f6f716b6b5bfb033d7ca63eb1deac056518368d8ca974f34` |
| Packaged tree, nine files | `a1a6cc933fca1eed969190be6eac4589f9ee0bdb2ab582eaa169c3bccfa76b36` |
| Native-dark source patch | `fd3a9df9804b3889a1888905610d201d213373926e90714c60a2adb058110b00` |
| Native-dark generated bundle patch | `a2c54d05fae4eb119825d287e5a4b21b27679fd9eb648990ed73f775a19f6322` |

The Stage C patch has 10 additions and 3 deletions in one upstream TypeScript file. Its generated bundle delta has 5 additions and 2 deletions. The cumulative source adaptation has 412 additions and 223 deletions across six TypeScript files. The generated UMD differs from pristine by 452 additions and 227 deletions. The manifest and other packaged files match Stage B byte for byte. The pristine Dark Reader dependency and MIT license are preserved.

## 2. Host results

Three tests reproduced marker loss on Stage B. They exercised ordinary activation with native dark already active, website transitions during rendering and after Disable, and an eligible explicit preview over the native theme. With the Stage C bundle, each test kept the expected markers and recorded zero conflict events and zero simulated plugin deactivations. The preview test also confirmed that ordinary activation was blocked by the synthetic native-dark input before the explicit preview ran.

All 71 package tests passed on macOS and on clean Linux. The replay rebuilt the pristine, Stage A, Stage B, and Stage C UMDs in sequence and compared each output byte for byte with its expected artifact. The Stage C browser package matched the final replay. [Baseline failures](/tmp/issue4-stage-c-red.txt), [macOS](/tmp/issue4-stage-c-macos.txt), [Linux](/tmp/issue4-stage-c-linux.txt), [upstream replay](/tmp/issue4-stage-c-replay.txt)

Decidueye passed the cumulative read-only review after verifying all 50 untracked paths and the exact package. The independent execution reproduced all three Stage B failures and ran 70 tests against Stage C. Its sandbox denied the remaining test's loopback bind. The earlier unsandboxed runs include the passing server test. The reviewer identified a non-blocking coverage gap for ordinary-page wiring and the default opt-out through served HTML. [Independent review](/tmp/issue4-stage-c-decidueye.md)

A separate jsdom smoke check loaded both real fixture URLs from the Stage C server. With no `nativeFixture` parameter, neither page installed a plugin or added native-dark controls. Both pages installed the controls with `nativeFixture=on` or `nativeFixture=off` and set the expected initial markers. This smoke check ran outside the maintained regression suite.

## 3. Safari controls

The verified package is staged at `/tmp/issue4-stage-c-package.25NNyChW/dist`. A loopback-only server started from that staging tree on port 4174. The site fixture takes a separate `nativeFixture=on` or `nativeFixture=off` input and simulates a WordPress plugin. The original strict CSP still applies to the preview and strict CSSOM fixtures, and Stage B's Safari evidence remains tied to its package.

The owner confirmed installation and completed folder selection after the temporary extension chooser stopped responding to automation. Safari registered the build with an identifier ending in `7D43274`. Safari’s Show in Finder opened the verified Stage C folder. After separate owner confirmation, Safari showed Stage C active only in the Isolation Lab with access on localhost. The older builds were off and the lab toolbar exposed only Stage C.

On Safari 27.2, the ordinary fixture started with the website’s native markers and dark color scheme. The card background was `rgb(35, 51, 74)`, renderer mode was absent, and both the conflict-event and plugin-deactivation counters were zero.

The owner ran two manual Enable/Disable cycles on that document. The page trace recorded the renderer entering and leaving `dynamic` mode both times. In the second cycle the site independently removed and restored its native markers while the renderer stayed in `dynamic` mode. With both themes active, the card computed to `rgb(28, 41, 59)` after the site reapplied its dark appearance. The transient inspector reading as mode cleared still showed the transformed color. After cleanup, the authored dark card returned to `rgb(35, 51, 74)` and there were zero renderer sync styles. After Disable the site switched to a white card and light color scheme, then back to the authored dark card and dark color scheme. The counters remained zero throughout. The temporary page observer was disconnected and removed.

The eligible explicit preview used the same website-native baseline, with the saved-preference input set to Off. The baseline filter was `none`. During preview the renderer mode changed to `dynamic`, the card background changed to `rgb(39, 47, 57)`, and the compatibility sample computed to `invert(1) hue-rotate(180deg) brightness(0.76) contrast(0.74) sepia(0.04)`. The website’s markers stayed on, the saved-preference input stayed Off, and both counters stayed zero. Turning the website’s own appearance off while the preview ran changed the card to `rgb(42, 44, 53)`. Turning it on again restored the overlapping colors from the start of preview. These results measure the simulated website theme and the separate synthetic eligibility inputs.

With Safari's localhost grant in place, three fresh explicit previews independently set synthetic permission to denied, synthetic access to invalid, or Pause Everywhere to on. The other gates remained eligible and the website’s synthetic native theme was off. All three showed the eligibility block, kept a white card, and left the compatibility sample at its authored `rgb(242, 233, 255)` with filter `none`. Renderer mode was absent and sync style count was zero in every case.

After manual Disable on the same active preview tab, the popup reported that Dark Reader was disabled. The card returned to the website’s authored dark background `rgb(35, 51, 74)` and text `rgb(225, 238, 255)`. The site’s preset, active class, active attribute, and dark color scheme remained. The compatibility sample returned to its authored `rgb(242, 233, 255)` with filter `none`. Both renderer attributes cleared and the sync style count returned to zero. The saved-preference input stayed Off, and the counters still showed zero deactivations and conflict events.

The fixture’s page status continued to say “Synthetic preview enabled with its bundled compatibility fix” after Disable. That text records the activation result and does not track the renderer’s current state. The popup, computed styles, and renderer attributes confirmed that rendering had stopped.

## 4. Checkpoint outcome

The bounded Stage C Safari controls passed for native-dark preservation, explicit preview and restoration, and the three synthetic eligibility gates. The fixture showed visual overlap when both themes were active. The earlier strict-CSP CSSOM timing, compatibility, and cancellation results apply to the Stage B package. These checks cover the synthetic localhost fixtures on Safari 27.2. Live WordPress behavior, broader stylesheet handling, and whole-process CPU overhead remain unqualified. Issue #4 stays open. [Stage B Safari evidence](cssom-qualification.md#3-safari-qualification)
