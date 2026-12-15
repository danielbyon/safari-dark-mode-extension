# Safari host observation

Date: 2026-12-14, Pacific time.

## Read-only host facts

| Item | Observation | What it proves |
| --- | --- | --- |
| Safari at /Applications/Safari.app | Bundle version 27.2 | The installed browser is available on this Mac. |
| Xcode | Version 27.2 | Xcode is installed; no project was built or used. |
| Safari web-extension converter | Present in the active Xcode toolchain | The converter is available; it was not invoked. |
| macOS appearance | AppleInterfaceStyle returned Dark | The host preference was Dark when read. This is not a screenshot or observation of popup rendering. |
| Safari tab-navigation preference | WebKitTabToLinksPreferenceKey was absent from the queried Safari defaults domain | The setting's actual UI value remains unknown. Absence of this key is not evidence that the setting is off. |
| macOS Keyboard Navigation | AppleKeyboardUIMode was absent from the queried global defaults domain | The setting's actual UI value remains unknown. Absence of this key is not evidence that keyboard navigation is off. |
| Accent color | AppleAccentColor was absent from the queried global defaults domain | The explicit accent value was not established. |

The owner also reported that Safari 27.2 is installed at /System/Cryptexes/App/System/Applications/Safari.app. This session independently read the version at /Applications/Safari.app only.

## Safari UI and temporary-extension route

Safari appeared as running in the computer-use inventory, but the native UI binding failed with cgWindowNotFound. The same host-control error prevented inspection of Safari Settings. No extension folder was added, no popup was opened, and no Safari or macOS setting was changed.

Apple documents adding a temporary extension folder in Safari Settings, Developer, Add Temporary Extension. The flow may require an unsigned-extension prompt or an already-enabled developer setting. This session could not determine whether the current host can use that flow without a setting change. The proposed route therefore remains unverified and the live Safari lane is stopped.

Apple's Safari keyboard guide describes webpage tab behavior. That behavior is a confound for the toolbar popup, so it cannot establish popup focus behavior. The requested Safari Advanced and macOS Keyboard Navigation settings were not recovered from defaults and could not be read in the UI.

Sources: [Running a Safari web extension](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension) and [Safari keyboard shortcuts and gestures](https://support.apple.com/guide/safari/keyboard-shortcuts-and-gestures-cpsh003/mac)

## Qualification status

- Safari 27.2 installation: verified.
- Isolated extension loading: NOT RUN.
- Native popup appearance and control rendering: NOT RUN.
- Light and dark popup comparison: NOT RUN.
- Actual accent color in popup controls: NOT RUN.
- Safari Advanced Tab setting and macOS Keyboard Navigation setting: UNKNOWN.
- Native Safari focus behavior, keyboard interaction, and accessibility: NOT RUN.
- iOS 17, iPadOS 17, and macOS 14 runtime: NOT RUN.
