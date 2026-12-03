import Foundation
import PreferenceStore
import SafariServices
import XCTest
@testable import BridgeControls

final class BridgeControlsTests: XCTestCase {
    func testBridgeReturnsTypedConflictsWithoutExposingDatabasePaths() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("preferences.sqlite")
        let original = BridgeControls.writeCommand(link: "blue", revision: 0)
        _ = try BridgeControls.answer(original, database: database)
        func errorCode(_ command: [String: Any], at url: URL) throws -> String {
            let request = NSExtensionItem()
            request.userInfo = [SFExtensionMessageKey: command]
            let item = BridgeControls.response(to: [request]) { url }
            let reply = try XCTUnwrap(item.userInfo?[SFExtensionMessageKey] as? [String: Any])
            XCTAssertEqual(Set(reply.keys), ["version", "error"])
            return try XCTUnwrap(reply["error"] as? String)
        }
        var changed = original
        changed["edits"] = ["link": "red"]
        XCTAssertEqual(try errorCode(changed, at: database), "operationIDReused")
        var unsupported = BridgeControls.writeCommand(link: "green", revision: 1)
        unsupported["version"] = 2
        XCTAssertEqual(try errorCode(unsupported, at: database), "unsupportedVersion")
        var stale = BridgeControls.writeCommand(link: "green", revision: 0)
        XCTAssertEqual(try errorCode(stale, at: database), "staleFields")
        stale["operationID"] = UUID().uuidString
        stale["target"] = ["scope": ["kind": "global"], "expected": "wrong-incarnation"]
        XCTAssertEqual(try errorCode(stale, at: database), "targetChanged")
        XCTAssertEqual(
            try errorCode(BridgeControls.writeCommand(link: "green", revision: 3), at: database),
            "futureRevision"
        )
        XCTAssertEqual(try errorCode(["version": 1, "action": "read"], at: directory), "database")
        XCTAssertThrowsError(try BridgeControls.database(in: ""))
    }

    func testNativeMessageUsesTheSafariKeyAndReportsAnUnavailableContainer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let missing = BridgeControls.response(to: []) {
            XCTFail("Missing messages must be rejected before opening storage")
            return directory
        }
        let error = try XCTUnwrap(missing.userInfo?[SFExtensionMessageKey] as? [String: Any])
        XCTAssertEqual(error["error"] as? String, "invalidOperation")
        let request = NSExtensionItem()
        request.userInfo = [SFExtensionMessageKey: ["version": 1, "action": "read"]]
        let response = BridgeControls.response(to: [request]) { directory.appendingPathComponent("settings.sqlite") }
        let snapshot = try XCTUnwrap(response.userInfo?[SFExtensionMessageKey] as? [String: Any])
        XCTAssertEqual(snapshot["revision"] as? Int, 0)
        let unavailable = BridgeControls.response(to: [request]) { throw PreferenceStoreError.databaseLocked }
        let denied = try XCTUnwrap(unavailable.userInfo?[SFExtensionMessageKey] as? [String: Any])
        XCTAssertEqual(denied["error"] as? String, "databaseLocked")
    }

    func testReadAndWriteUseTheSameRevisionAsAnIndependentAppReader() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appendingPathComponent("preferences.sqlite")
        let initial = try BridgeControls.answer(["version": 1, "action": "read"], database: database)
        XCTAssertEqual(initial["revision"] as? Int, 0)
        let command = BridgeControls.writeCommand(link: "purple", revision: 0)
        let committed = try BridgeControls.answer(command, database: database)
        XCTAssertEqual(committed["operationID"] as? String, command["operationID"] as? String)
        let replay = try BridgeControls.answer(command, database: database)
        XCTAssertEqual(replay["revision"] as? Int, 1)
        let row = try PreferenceStore.open(at: database).read(.global)
        XCTAssertEqual(row.fields["link"], .string("purple"))
        XCTAssertEqual(row.revision, 1)
        var redirected = command
        redirected["target"] = ["scope": ["kind": "device"], "expected": "device"]
        XCTAssertThrowsError(try BridgeControls.answer(redirected, database: database))
        for invalid: [String: Any] in [
            ["version": 2, "action": "read"],
            ["version": 1, "action": "read", "url": "https://example.com"],
            ["version": 1, "action": "delete"],
        ] {
            XCTAssertThrowsError(try BridgeControls.answer(invalid, database: database))
        }
        let fresh = try BridgeControls.answer(["version": 1, "action": "read"], database: database)
        XCTAssertEqual(fresh["fields"] as? [String: String], ["link": "purple"])
    }
}
