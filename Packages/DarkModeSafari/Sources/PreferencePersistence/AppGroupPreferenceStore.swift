import Foundation

/// Opens the preference database in the configured App Group container.
public enum AppGroupPreferenceStore {
    /// The database file shared by the app and Safari extension.
    public static let databaseFileName = "preferences.sqlite"

    /// Opens the database inside the container for `groupIdentifier`.
    ///
    /// Tests can inject the container lookup. If the system cannot provide the
    /// configured container, this method throws instead of opening a private store.
    public static func open(
        groupIdentifier: String,
        containerURLProvider: (String) -> URL? = { identifier in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        }
    ) throws -> PreferenceStore {
        guard !groupIdentifier.isEmpty else {
            throw AppGroupPreferenceStoreError.invalidGroupIdentifier
        }
        guard let containerURL = containerURLProvider(groupIdentifier) else {
            throw AppGroupPreferenceStoreError.containerUnavailable
        }

        let databaseURL = containerURL.appendingPathComponent(databaseFileName, isDirectory: false)
        return try PreferenceStore.open(at: databaseURL)
    }
}

/// Errors returned when the configured App Group store cannot be opened.
public enum AppGroupPreferenceStoreError: Error, Equatable {
    /// The host did not provide an App Group identifier.
    case invalidGroupIdentifier

    /// The operating system did not provide a container for the identifier.
    case containerUnavailable
}
