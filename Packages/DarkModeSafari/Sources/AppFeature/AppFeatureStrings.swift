import Foundation

/// English labels loaded from the app feature package's string catalog.
enum AppFeatureStrings {
    static let appTitle = String(localized: "Dark Mode for Safari", bundle: .module)
    static let settings = String(localized: "Settings", bundle: .module)
    static let applicationInformation = String(localized: "Application information", bundle: .module)
    static let defaultActivation = String(localized: "Default activation mode", bundle: .module)
    static let deviceSettings = String(localized: "Device settings", bundle: .module)
    static let deviceSettingsUnavailable = String(
        localized: "Device settings could not be read or updated.",
        bundle: .module
    )
    static let alwaysOn = String(localized: "Always On", bundle: .module)
    static let alwaysOff = String(localized: "Always Off", bundle: .module)
    static let followSystem = String(localized: "Follow System", bundle: .module)
    static let schedule = String(localized: "Schedule", bundle: .module)
    static let savedMode = String(localized: "Saved mode", bundle: .module)
    static let notSet = String(localized: "Not set", bundle: .module)
    static let schedulePreserved = String(
        localized: "Schedule is saved as a separate mode. Choose another mode to replace it.",
        bundle: .module
    )
    static let chooseDefaultActivation = String(localized: "Choose default activation", bundle: .module)
    static let changeDefaultActivation = String(localized: "Change default activation", bundle: .module)
    static let loadingDefaultActivation = String(localized: "Loading default activation", bundle: .module)
    static let activationReadWriteFailed = String(
        localized: "The saved default activation could not be read or updated.",
        bundle: .module
    )
    static let activationConflictReadFailed = String(
        localized: "Default activation changed elsewhere, but its current value could not be read.",
        bundle: .module
    )
    static let activationInvalidResponse = String(
        localized: "Default activation returned an invalid response.",
        bundle: .module
    )
    static let activationStale = String(
        localized: "Default activation changed elsewhere. Review the current value and try again.",
        bundle: .module
    )
    static let pauseEverywhere = String(localized: "Pause Everywhere", bundle: .module)
    static let loadingPauseEverywhere = String(localized: "Loading Pause Everywhere", bundle: .module)
    static let pauseReadWriteFailed = String(
        localized: "Pause Everywhere couldn't be read or updated.",
        bundle: .module
    )
    static let pauseConflictReadFailed = String(
        localized: "Pause Everywhere changed elsewhere, but its latest state couldn't be read.",
        bundle: .module
    )
    static let pauseInvalidResponse = String(
        localized: "Pause Everywhere returned an invalid response.",
        bundle: .module
    )
    static let pauseStale = String(
        localized: "Pause Everywhere changed elsewhere. Try again.",
        bundle: .module
    )
    static let sharedPreferencesUnavailable = String(localized: "Shared preferences are unavailable.", bundle: .module)
    static let retry = String(localized: "Retry", bundle: .module)
    static let version = String(localized: "Version", bundle: .module)
    static let setupAndRecovery = String(localized: "Setup & Recovery", bundle: .module)
    static let setupIntroduction = String(
        localized: "Choose a default activation mode. You can change it later in Settings.",
        bundle: .module
    )
    static let safariExtensionAccess = String(localized: "Safari extension access", bundle: .module)
    static let extensionStatusNotChecked = String(
        localized: "Safari extension status has not been checked.",
        bundle: .module
    )
    static let extensionStatusEnabled = String(
        localized: "Safari reports that the extension is enabled.",
        bundle: .module
    )
    static let extensionStatusDisabled = String(
        localized: "Safari reports that the extension is disabled.",
        bundle: .module
    )
    static let extensionStatusUnknown = String(
        localized: "Safari could not report the extension status. Check it in Safari Settings.",
        bundle: .module
    )
    static let checkSafariStatus = String(localized: "Check Safari status", bundle: .module)
    static let openSafariSettings = String(localized: "Open Safari Settings", bundle: .module)
    static let safariSettingsHandoffFailed = String(
        localized: "Safari Settings could not be opened. Use Safari's Extensions settings to check access.",
        bundle: .module
    )
    static let websiteAccessGuidance = String(
        localized: "Website access is separate. Grant it in Safari when prompted.",
        bundle: .module
    )
    static let manualSafariSetupIOS17 = String(
        localized: "For iOS/iPadOS 17, open Settings > Safari > Extensions > Dark Mode for Safari, then turn on Allow Extension.",
        bundle: .module
    )
    static let manualSafariSetupIOS18AndLater = String(
        localized: "For iOS/iPadOS 18+, open Settings > Apps > Safari > Extensions > Dark Mode for Safari, then turn on Allow Extension.",
        bundle: .module
    )
    static let skipForNow = String(localized: "Skip for now", bundle: .module)
}
