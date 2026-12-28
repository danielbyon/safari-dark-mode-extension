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
}
