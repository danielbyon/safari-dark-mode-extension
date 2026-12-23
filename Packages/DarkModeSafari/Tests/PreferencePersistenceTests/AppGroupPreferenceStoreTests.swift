import Foundation
import SQLiteData
import XCTest
@testable import PreferencePersistence

final class AppGroupPreferenceStoreTests: XCTestCase {
    func testSafariDoesNotCreateAMissingStoreOrUpgradeAnOldStore() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        func readPause() throws -> PreferenceSnapshot {
            try AppGroupPreferenceStore.openPauseReader(groupIdentifier: "group.example.debug") { _ in container }
                .read(.device)
        }

        XCTAssertThrowsError(try readPause())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: container.path), [])

        let url = container.appendingPathComponent(AppGroupPreferenceStore.databaseFileName)
        let oldStore = try DatabaseQueue(path: url.path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("legacy") { db in
            try db.execute(sql: "CREATE TABLE legacy (id INTEGER PRIMARY KEY)")
        }
        try migrator.migrate(oldStore)
        let before = try databaseFiles(in: container)
        XCTAssertThrowsError(try readPause()) { error in
            XCTAssertEqual(error as? AppGroupPreferenceStoreError, .storeNotReady)
        }
        try assertUnchanged(before, in: container)
        XCTAssertEqual(try oldStore.read { try migrator.appliedIdentifiers($0) }, ["legacy"])
    }

    func testSafariReadsExistingWALStoreBeforeAndAfterWriterCloses() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let group = "group.example.debug"
        let url = container.appendingPathComponent(AppGroupPreferenceStore.databaseFileName)
        let previous = try PreferenceStore.open(at: url)
        let committed = try previous.apply(PreferenceOperation(
            operationID: UUID().uuidString,
            baseRevision: 0,
            target: PreferenceTarget(scope: .device, expected: "device"),
            action: .edit,
            edits: ["paused": .bool(true)]
        ))
        let expected = try previous.read(.device)
        XCTAssertEqual(expected.fields, ["paused": .bool(true)])
        XCTAssertEqual(expected.revision, committed.revision)
        let receipts = try previous.database.read { try PreferenceMutationReceiptRecord.all.fetchAll($0) }
        XCTAssertEqual(receipts.map(\.id), try [XCTUnwrap(committed.operationID)])
        XCTAssertEqual(try previous.database.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }, "wal")

        func readPause() throws -> PreferenceSnapshot {
            let reader = try AppGroupPreferenceStore.openPauseReader(groupIdentifier: group) { _ in container }
            return try reader.read(.device)
        }

        XCTAssertEqual(try readPause(), expected)
        XCTAssertEqual(try previous.read(.device), expected)
        try previous.database.close()
        XCTAssertEqual(try readPause(), expected)

        // Inspect the result without reopening a writer that could migrate or restore WAL mode.
        var configuration = Configuration()
        configuration.readonly = true
        let verifier = try DatabaseQueue(path: url.path, configuration: configuration)
        try verifier.read { db in
            XCTAssertEqual(try String.fetchOne(db, sql: "PRAGMA journal_mode"), "wal")
            XCTAssertEqual(try PreferenceStore.read(.device, in: db), expected)
            XCTAssertEqual(try PreferenceMutationReceiptRecord.all.fetchAll(db), receipts)
        }
    }

    func testSafariRejectsMissingDeviceSeedWithoutRepairingIt() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }

        let group = "group.example.debug"
        let store = try AppGroupPreferenceStore.open(groupIdentifier: group) { _ in container }
        try store.database.write { db in
            try db.execute(sql: "DELETE FROM preference_scopes WHERE kind = 'device'")
        }
        let reader = try AppGroupPreferenceStore.openPauseReader(groupIdentifier: group) { _ in container }
        XCTAssertThrowsError(try reader.read(.device)) { error in
            XCTAssertEqual(error as? AppGroupPreferenceStoreError, .storeNotReady)
        }
        XCTAssertThrowsError(try reader.read(.global))
        XCTAssertNil(try store.read(.device).incarnation)
    }

    private func assertUnchanged(_ before: [String: Data], in container: URL) throws {
        let after = try databaseFiles(in: container)
        XCTAssertEqual(Set(after.keys), Set(before.keys))
        for (name, data) in before {
            XCTAssertEqual(after[name], data, name)
        }
    }

    private func databaseFiles(in container: URL) throws -> [String: Data] {
        let urls = try FileManager.default.contentsOfDirectory(at: container, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: urls.map { try ($0.lastPathComponent, Data(contentsOf: $0)) })
    }

    func testOpensTheDatabaseInTheInjectedContainer() throws {
        let groupIdentifier = "group.example.DarkModeSafari.debug"
        let containerURL = FileManager.default
            .temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: containerURL) }

        var resolvedGroupIdentifier: String?
        let store = try AppGroupPreferenceStore.open(groupIdentifier: groupIdentifier) { identifier in
            resolvedGroupIdentifier = identifier
            return containerURL
        }

        let databaseURL = containerURL.appendingPathComponent(AppGroupPreferenceStore.databaseFileName)
        XCTAssertEqual(resolvedGroupIdentifier, groupIdentifier)
        XCTAssertTrue(FileManager.default.fileExists(atPath: databaseURL.path))
        _ = store
    }

    func testDoesNotFallBackWhenTheContainerIsUnavailable() throws {
        let containerURL = FileManager.default
            .temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: containerURL) }

        XCTAssertThrowsError(
            try AppGroupPreferenceStore.open(groupIdentifier: "group.example.DarkModeSafari.debug") { _ in nil }
        ) { error in
            XCTAssertEqual(error as? AppGroupPreferenceStoreError, .containerUnavailable)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: containerURL.path))
    }

    func testRejectsAnEmptyGroupIdentifierBeforeContainerLookup() throws {
        var lookupWasCalled = false

        XCTAssertThrowsError(try AppGroupPreferenceStore.open(groupIdentifier: "") { _ in
            lookupWasCalled = true
            return nil
        }) { error in
            XCTAssertEqual(error as? AppGroupPreferenceStoreError, .invalidGroupIdentifier)
        }
        XCTAssertFalse(lookupWasCalled)
    }
}
