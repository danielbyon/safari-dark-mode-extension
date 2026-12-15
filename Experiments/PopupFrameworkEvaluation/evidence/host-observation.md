# Safari host observations

Date: 2026-12-14, Pacific time.

## Read-only host facts

| Item | Observation | Evidence limit |
| --- | --- | --- |
| Safari at `/Applications/Safari.app` | Bundle version 27.2 | Confirms the installed browser version on this Mac. |
| Safari at `/System/Cryptexes/App/System/Applications/Safari.app` | The Owner reported version 27.2 at this path | Owner-reported installation; this session independently read `/Applications/Safari.app`. |
| Xcode | Version 27.2 | Xcode is installed. The generated evaluation projects were built locally. |
| Safari extension packager | Present in the active Xcode toolchain | It generated the four isolated host projects. |
| macOS appearance | `AppleInterfaceStyle` returned `Dark` | Captures the system appearance setting. It does not establish popup rendering. |
| Safari Advanced tab navigation | The queried `WebKitTabToLinksPreferenceKey` was absent | The actual UI setting remains unknown. |
| macOS Keyboard Navigation | The queried `AppleKeyboardUIMode` was absent | The actual UI setting remains unknown. |
| Accent color | The queried `AppleAccentColor` was absent | The explicit accent value remains unknown. |
| Safari Technology Preview | No application bundle was found in `/Applications` | No second Safari host was available there. |

## Isolated host and UI access

Four separate macOS extension host projects were generated under `host/generated/`. All four built with Xcode's “Sign to Run Locally” identity, without a team or provisioning profile, and their app and extension signatures verified. The packager warned that each manifest lacks icons; builds still succeeded. These operations did not launch an app or load an extension.

The Safari UI binding failed with Computer Use server error `-10005: cgWindowNotFound` when selecting `com.apple.Safari`. This prevented reading Safari Settings and using Safari Web Inspector. Work stopped at that UI access failure. No alternate UI route was used, no profile was created, no extension was activated, and no Safari or macOS setting was changed. No personal Safari data was accessed.

Apple documents temporary extension loading and says Safari's Developer controls can enable unsigned extensions. Apple's Profiles guide says profiles keep separate website data and extension activation while some settings remain shared. The current Developer setting and profile availability could not be inspected. The local Xcode route therefore proves packaging and local signing only; it does not establish that Safari can load these candidates within the current constraints. To resume, an accessible Safari UI session and a clean evaluation profile with unsigned-extension loading already permitted are needed. If the setting is off, the Owner must decide whether to enable that shared Developer setting and authorize activating only these local evaluation apps in the profile.

Sources: [Apple: Running a Safari web extension](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension), [Apple: Building and testing a Safari web extension](https://developer.apple.com/documentation/safariservices/building-and-testing-your-safari-web-extension), [Apple: Safari Profiles](https://support.apple.com/en-sg/105100), and [Safari keyboard shortcuts and gestures](https://support.apple.com/guide/safari/keyboard-shortcuts-and-gestures-cpsh003/mac).

## Qualification status

| Evidence | Status |
| --- | --- |
| Safari 27.2 installation | Verified on this Mac |
| Four isolated host projects and local signatures | Verified; apps not launched |
| Dedicated evaluation Safari profile | NOT RUN |
| Isolated extension loading | NOT RUN |
| Actual toolbar popup appearance, controls, and light/dark comparison | NOT RUN |
| Popup accent color, keyboard focus, accessibility tree, and async states | NOT RUN |
| Safari Advanced tab-navigation and macOS Keyboard Navigation settings | UNKNOWN |
| Five-open startup measurements | NOT RUN |
| Actual offline startup and CSP behavior | NOT RUN |
| iOS 17, iPadOS 17, and macOS 14 runtime | NOT RUN |
