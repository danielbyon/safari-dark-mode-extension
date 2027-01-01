import Foundation
import SQLiteData

/// Opens the preference database in the configured App Group container.
public enum AppGroupPreferenceStore {
    /// The database file shared by the app and Safari extension.
    public static let databaseFileName = "preferences.sqlite"

    /// Resolves the shared database path without opening the database.
    public static func databaseURL(
        groupIdentifier: String,
        containerURLProvider: (String) -> URL? = { identifier in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        }
    ) throws -> URL {
        guard !groupIdentifier.isEmpty else {
            throw AppGroupPreferenceStoreError.invalidGroupIdentifier
        }
        guard let containerURL = containerURLProvider(groupIdentifier) else {
            throw AppGroupPreferenceStoreError.containerUnavailable
        }

        return containerURL.appendingPathComponent(databaseFileName, isDirectory: false)
    }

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
        try PreferenceStore.open(at: databaseURL(
            groupIdentifier: groupIdentifier,
            containerURLProvider: containerURLProvider
        ))
    }

    /// Opens the app's existing database without creating or migrating it.
    /// SQLite manages its own WAL sidecars while the connection reads committed data.
    public static func openPauseReader(
        groupIdentifier: String,
        containerURLProvider: (String) -> URL? = { identifier in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        }
    ) throws -> PauseEverywhereReadPort {
        try PauseEverywhereReadPort(reader: existingReader(groupIdentifier, containerURLProvider))
    }

    /// Only the committed website operation may use this read-only connection.
    public static func openAppearanceReader(
        groupIdentifier: String,
        containerURLProvider: (String) -> URL? = { identifier in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        }
    ) throws -> CommittedAppearanceReadPort {
        try CommittedAppearanceReadPort(reader: existingReader(groupIdentifier, containerURLProvider))
    }

    /// Check the app's database read-only before opening a writable connection.
    /// GRDB may create an empty file if the original disappears between opens.
    /// The write transaction checks readiness again and never runs migrations.
    public static func openPopupWriter(
        groupIdentifier: String,
        containerURLProvider: (String) -> URL? = { identifier in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        }
    ) throws -> PopupPreferenceWritePort {
        let url = try databaseURL(groupIdentifier: groupIdentifier, containerURLProvider: containerURLProvider)
        var configuration = Configuration()
        configuration.readonly = true
        let reader = try DatabaseQueue(path: url.path, configuration: configuration)
        try reader.read(PopupPreferenceWritePort.requireReady)
        return try PopupPreferenceWritePort(writer: DatabaseQueue(path: url.path))
    }

    private static func existingReader(
        _ groupIdentifier: String,
        _ provider: (String) -> URL?
    ) throws -> DatabaseQueue {
        let url = try databaseURL(groupIdentifier: groupIdentifier, containerURLProvider: provider)
        var configuration = Configuration()
        configuration.readonly = true
        return try DatabaseQueue(path: url.path, configuration: configuration)
    }
}

/// Errors returned when the configured App Group store cannot be opened.
public enum AppGroupPreferenceStoreError: Error, Equatable {
    /// The host did not provide an App Group identifier.
    case invalidGroupIdentifier

    /// The operating system did not provide a container for the identifier.
    case containerUnavailable

    /// The app has not yet prepared a compatible shared database.
    case storeNotReady
}
