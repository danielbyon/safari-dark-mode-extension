import Foundation
import SQLiteData
import XCTest
@testable import PreferencePersistence

final class CommittedAppearanceTests: XCTestCase {
    private func request(_ keys: [PreferenceScope]) throws -> ExtensionMessageRequest {
        let scopes = try JSONSerialization.jsonObject(with: JSONEncoder().encode(keys))
        let data = try JSONSerialization.data(withJSONObject: [
            "requestID": "read-1",
            "operation": "readCommittedAppearance",
            "version": 1,
            "scopes": scopes,
        ])
        return try JSONDecoder().decode(ExtensionMessageRequest.self, from: data)
    }

    func testRestrictivePageCannotDisappearIntoInheritance() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        let store = try AppGroupPreferenceStore.open(groupIdentifier: "group.test") { _ in container }
        let port = try AppGroupPreferenceStore.openAppearanceReader(groupIdentifier: "group.test") { _ in container }
        let dispatcher = ExtensionMessageDispatcher(preferences: port)
        let host = try PreferenceScope(kind: .host, host: "localhost")
        let root = try PreferenceScope(kind: .section, host: "localhost", path: "/")
        let page = try PreferenceScope(kind: .page, host: "localhost", path: "/")
        let keys = [host, root, page]
        let read = try request(keys)
        XCTAssertTrue(SafariNativeMessageAdmission.allows(read))
        XCTAssertThrowsError(try port.read(.global))
        let pause = try AppGroupPreferenceStore.openPauseReader(groupIdentifier: "group.test") { _ in container }
        XCTAssertEqual(ExtensionMessageDispatcher(preferences: pause).dispatch(read).status, "failure")
        for invalid in [[host, page], [root, page], keys + [page], [.device] + keys, [host, root, root, page]] {
            XCTAssertFalse(try SafariNativeMessageAdmission.allows(request(invalid)))
        }
        let empty = try XCTUnwrap(dispatcher.dispatch(read).projection)
        XCTAssertEqual(empty.scopes.map(\.state), ["present", "present", "absent", "absent", "absent"])
        for (revision, key) in [host, page].enumerated() {
            _ = try store.apply(PreferenceOperation(
                operationID: UUID().uuidString,
                baseRevision: revision,
                target: PreferenceTarget(scope: key, expected: nil),
                action: .edit,
                edits: ["activation": .string(key == page ? "off" : "on")]
            ))
        }
        let reply = dispatcher.dispatch(read)
        XCTAssertEqual(reply.requestID, read.requestID)
        XCTAssertEqual(reply.operation, read.operation)
        let result = try XCTUnwrap(reply.projection)
        XCTAssertEqual(result.revision, 2)
        XCTAssertEqual(result.scopes.last?.fields?["activation"], .string("off"))
        let original = try XCTUnwrap(result.scopes.last?.incarnation)
        func replaceIncarnation(_ value: String) throws {
            try store.database.write { db in
                try db.execute(
                    sql: "UPDATE preference_scopes SET incarnation = ? WHERE kind = 'page'",
                    arguments: [value]
                )
            }
        }
        try replaceIncarnation(UUID().uuidString)
        XCTAssertNil(dispatcher.dispatch(read).projection, "A different UUID hides the restrictive page field")
        try replaceIncarnation(original)
        XCTAssertEqual(dispatcher.dispatch(read).projection?.scopes.last?.fields?["activation"], .string("off"))

        _ = try store.apply(PreferenceOperation(
            operationID: UUID().uuidString,
            baseRevision: 2,
            target: PreferenceTarget(scope: page, expected: original),
            action: .delete,
            edits: [:]
        ))
        XCTAssertEqual(dispatcher.dispatch(read).projection?.scopes.last?.state, "absent")
        let recreated = UUID().uuidString
        _ = try store.apply(PreferenceOperation(
            operationID: recreated,
            baseRevision: 3,
            target: PreferenceTarget(scope: page, expected: nil),
            action: .edit,
            edits: ["activation": .string("off")]
        ))
        XCTAssertEqual(dispatcher.dispatch(read).projection?.scopes.last?.fields?["activation"], .string("off"))
        try replaceIncarnation(original)
        XCTAssertNil(dispatcher.dispatch(read).projection, "Cleared history cannot stand in for the live incarnation")
        try replaceIncarnation(recreated)
        _ = try store.apply(PreferenceOperation(
            operationID: UUID().uuidString,
            baseRevision: 4,
            target: PreferenceTarget(scope: page, expected: recreated),
            action: .edit,
            edits: ["activation": .null]
        ))
        let cleared = try XCTUnwrap(dispatcher.dispatch(read).projection?.scopes.last)
        XCTAssertEqual(cleared.state, "present")
        XCTAssertEqual(cleared.fields, [:])
        try replaceIncarnation(original)
        XCTAssertNil(dispatcher.dispatch(read).projection, "The latest clear also identifies its incarnation")
        try replaceIncarnation(recreated)
        try store.database.write { db in
            try db.execute(sql: "UPDATE preference_scopes SET incarnation = NULL WHERE kind = 'page'")
        }
        XCTAssertEqual(dispatcher.dispatch(read).status, "failure")
        XCTAssertNil(dispatcher.dispatch(read).projection)
    }

    func testMissingSingletonFailsAndReadTransactionPinsBothSettings() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("preferences.sqlite")
        let store = try PreferenceStore.open(at: url)
        let writer = try PreferenceStore.open(at: url)
        try store.database.read { db in
            XCTAssertEqual(try PreferenceStore.currentRevision(in: db), 0)
            _ = try writer.apply(PreferenceOperation(
                operationID: UUID().uuidString,
                baseRevision: 0,
                target: PreferenceTarget(scope: .device, expected: "device"),
                action: .edit,
                edits: ["paused": .bool(true)]
            ))
            let old = try PreferenceStore.projection([], in: db)
            XCTAssertEqual(old.revision, 0)
            XCTAssertFalse(old.paused)
        }
        let fresh = try store.database.read { try PreferenceStore.projection([], in: $0) }
        XCTAssertEqual(fresh.revision, 1)
        XCTAssertTrue(fresh.paused)
        try store.database.write { try $0.execute(sql: "DELETE FROM preference_scopes WHERE kind = 'device'") }
        XCTAssertThrowsError(try store.database.read { try PreferenceStore.projection([], in: $0) })
    }
}
