import Foundation
import PreferencePersistence
import XCTest

final class AppGroupPreferenceStoreTests: XCTestCase {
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
