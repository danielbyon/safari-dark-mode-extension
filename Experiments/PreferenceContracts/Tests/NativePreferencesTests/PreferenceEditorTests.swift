import ComposableArchitecture
import Foundation
import PreferenceStore
import XCTest
@testable import NativePreferences

@MainActor
final class PreferenceEditorTests: XCTestCase {
    private let id = UUID(1)

    func testRefreshKeepsDraftBaseAndTargetUntilRetargetOrDiscard() async throws {
        let db = try SampleDatabase()
        let saved = try db.settings()
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write)
        } withDependencies: { $0.uuid = .incrementing }
        let original = try PreferenceEditor.Draft(
            target: XCTUnwrap(saved.target(db.host)),
            baseRevision: 0,
            link: .string("yellow")
        )
        await store.send(.linkEdited(.string("yellow"))) {
            $0.draft = original
            $0.editGeneration = 1
        }
        _ = try db.commit(.global, ["brightness": .number(80)])
        let latest = try db.settings()
        await store.send(.refreshTapped) { $0.refresh = .loading(UUID(0)) }
        await store.receive(\.readFinished) {
            $0.saved = latest
            $0.refresh = .ready
        }
        let page = try PreferenceEditor.Draft(
            target: XCTUnwrap(latest.target(db.page)),
            baseRevision: 1,
            link: .string("yellow")
        )
        await store.send(.scopeSelected(db.page)) {
            $0.selected = db.page
            $0.draft = page
            $0.editGeneration = 2
        }
        await store.send(.linkEdited(.null)) {
            $0.draft?.link = .null
            $0.editGeneration = 3
        }
        await store.send(.discardTapped(3)) {
            $0.draft = nil
            $0.editGeneration = 4
            $0.refresh = .loading(UUID(1))
        }
        await store.receive(\.readFinished) { $0.refresh = .ready }
        XCTAssertEqual(try db.settings(), latest)
    }

    func testDelayedDiscardReadKeepsAnIdenticalNewDraftAndItsConflictPrecondition() async throws {
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["link": .string("blue")])
        let saved = try db.settings()
        let draft = try PreferenceEditor.Draft(
            target: XCTUnwrap(saved.target(db.host)),
            baseRevision: 1,
            link: .string("yellow")
        )
        let (gate, release) = AsyncStream<Void>.makeStream()
        let requestID = id
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved, draft: draft)) {
            PreferenceEditor(read: {
                for await _ in gate {}
                return try db.settings()
            }, write: db.write)
        } withDependencies: { $0.uuid = .constant(requestID) }

        _ = try db.commit(db.host, ["link": .string("red")])
        let latest = try db.settings()
        await store.send(.discardTapped(0)) {
            $0.draft = nil
            $0.editGeneration = 1
            $0.refresh = .loading(requestID)
        }
        await store.send(.linkEdited(.string("yellow"))) {
            $0.draft = draft
            $0.editGeneration = 2
        }
        await store.send(.discardTapped(0))
        await store.send(.readFinished(UUID(9), .failure(.unavailable)))
        release.finish()
        await store.receive(\.readFinished) {
            $0.saved = latest
            $0.refresh = .ready
        }
        await store.send(.readFinished(requestID, .failure(.unavailable)))
        XCTAssertEqual(store.state.saved.revision, 2)
        XCTAssertEqual(store.state.draft, draft)
    }

    func testSaveAsDefaultWritesOnlyTheEditedFieldThroughTheNativeStore() async throws {
        let db = try SampleDatabase()
        _ = try db.commit(db.page, ["link": .string("green")])
        _ = try db.commit(.global, ["brightness": .number(80)])
        let saved = try db.settings()
        let draft = try PreferenceEditor.Draft(
            target: XCTUnwrap(saved.target(db.host)),
            baseRevision: 2,
            link: .string("yellow")
        )
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved, draft: draft)) {
            PreferenceEditor(read: db.settings, write: db.write)
        } withDependencies: { $0.uuid = .constant(id) }
        let sent = try db.command(
            target: XCTUnwrap(saved.target(.global)),
            value: .string("yellow"),
            revision: 2,
            id: id
        )
        await store.send(.saveTapped(.global)) { $0.submission = .saving(sent, draftChanged: false) }
        await store.receive(\.writeFinished) {
            $0.saved = try db.settings()
            $0.draft = nil
            $0.submission = .idle
        }
        let disk = try PreferenceStore.open(at: db.url)
        XCTAssertEqual(try disk.read(.global).fields, ["brightness": .number(80), "link": .string("yellow")])
        XCTAssertEqual(try disk.read(db.page).fields, ["link": .string("green")])
        XCTAssertNil(try disk.read(db.host).incarnation)
    }

    func testOldReplyCannotDiscardNewerEditsOrRegressObservedRevision() async throws {
        let db = try SampleDatabase()
        let saved = try db.settings()
        let target = try XCTUnwrap(saved.target(db.host))
        let sent = db.command(target: target, value: .string("yellow"), revision: 0, id: id)
        let write = try db.write(sent)
        _ = try db.commit(.global, ["brightness": .number(80)])
        let latest = try db.settings()
        let draft = PreferenceEditor.Draft(target: target, baseRevision: 0, link: .string("yellow"))
        let store = TestStore(initialState: PreferenceEditor.State(
            selected: db.host,
            saved: latest,
            draft: draft,
            submission: .saving(sent, draftChanged: false)
        )) { PreferenceEditor(read: db.settings, write: db.write) }
        await store.send(.linkEdited(.string("purple"))) {
            $0.draft?.link = .string("purple")
            $0.editGeneration = 1
            $0.submission = .saving(sent, draftChanged: true)
        }
        await store.send(.writeFinished(UUID().uuidString, .success(write)))
        await store.send(.writeFinished(id.uuidString, .success(write))) {
            $0.submission = .idle
        }
        XCTAssertEqual(store.state.saved.revision, 2)
        XCTAssertEqual(store.state.draft?.target, target)
        XCTAssertEqual(store.state.draft?.baseRevision, 0)
    }

    func testMismatchedReceiptCannotClearTheDraft() async throws {
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["link": .string("blue")])
        let saved = try db.settings()
        let target = try XCTUnwrap(saved.target(db.host))
        let sent = db.command(target: target, value: .null, revision: 1, id: id)
        let written = try db.write(sent)
        let valid = try XCTUnwrap(JSONSerialization
            .jsonObject(with: JSONEncoder().encode(written.receipt)) as? [String: Any])
        let draft = PreferenceEditor.Draft(target: target, baseRevision: 1, link: .null)
        let changes: [[String: Any]] = [
            ["operationID": UUID().uuidString],
            ["version": 2],
            ["scope": ["kind": "global"]],
            ["revision": 1],
            ["revision": 3],
            ["incarnation": NSNull()],
            ["incarnation": "unrelated"],
        ]
        for change in changes {
            let wire = valid.merging(change) { _, new in new }
            let receipt = try JSONDecoder().decode(
                PreferenceSnapshot.self,
                from: JSONSerialization.data(withJSONObject: wire)
            )
            let store = TestStore(initialState: PreferenceEditor.State(
                selected: db.host,
                saved: saved,
                draft: draft,
                submission: .saving(sent, draftChanged: false)
            )) { PreferenceEditor(read: db.settings, write: db.write) }
            let reply = SampleWrite(receipt: receipt, settings: written.settings)
            await store.send(.writeFinished(id.uuidString, .success(reply))) {
                $0.submission = .failed(sent, .invalidReceipt)
            }
            XCTAssertEqual(store.state.draft, draft)
        }
    }

    func testUncertainWriteRetriesTheAdmittedIDAndRefreshesPastItsReceipt() async throws {
        let db = try SampleDatabase()
        let original = try db.settings()
        let target = try XCTUnwrap(original.target(db.host))
        let admitted = db.command(target: target, value: .string("blue"), revision: 0, id: id)
        _ = try db.write(admitted)
        _ = try db.commit(.global, ["brightness": .number(90)])
        let latest = try db.settings()
        let draft = PreferenceEditor.Draft(target: target, baseRevision: 0, link: .string("blue"))
        let store = TestStore(initialState: PreferenceEditor.State(
            selected: db.host,
            saved: original,
            draft: draft,
            submission: .failed(admitted, .storeFailure)
        )) { PreferenceEditor(read: db.settings, write: db.write) }
        await store.send(.saveTapped(.selected)) { $0.submission = .saving(admitted, draftChanged: false) }
        await store.receive(\.writeFinished) {
            $0.saved = latest
            $0.draft = nil
            $0.submission = .idle
        }
        XCTAssertEqual(try db.settings().revision, 2)
    }

    func testAnOverlappingExternalWriteReportsFailureAndPreservesUseDefault() async throws {
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["link": .string("blue")])
        let saved = try db.settings()
        let target = try XCTUnwrap(saved.target(db.host))
        let draft = PreferenceEditor.Draft(target: target, baseRevision: 1, link: .null)
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved, draft: draft)) {
            PreferenceEditor(read: db.settings, write: db.write)
        } withDependencies: { $0.uuid = .constant(id) }
        _ = try db.commit(db.host, ["link": .string("green")])
        let sent = db.command(target: target, value: .null, revision: 1, id: id)
        await store.send(.saveTapped(.selected)) { $0.submission = .saving(sent, draftChanged: false) }
        await store.receive(\.writeFinished) { $0.submission = .failed(sent, .conflict) }
        XCTAssertEqual(store.state.draft, draft)
        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(db.host).fields["link"], .string("green"))
    }
}

/// Each test gets a dedicated database beside the XCTest build products and reopens it for readback.
final class SampleDatabase: Sendable {
    let directory: URL
    let url: URL
    let host: PreferenceScope
    let page: PreferenceScope

    init() throws {
        let products = Bundle(for: PreferenceEditorTests.self).bundleURL.deletingLastPathComponent()
        directory = products.appendingPathComponent("native-sample-" + UUID().uuidString, isDirectory: true)
        url = directory.appendingPathComponent("preferences.sqlite")
        host = try JSONDecoder().decode(
            PreferenceScope.self,
            from: Data(#"{"kind":"host","host":"www.example.com"}"#.utf8)
        )
        page = try JSONDecoder().decode(
            PreferenceScope.self,
            from: Data(#"{"kind":"page","host":"www.example.com","path":"/docs"}"#.utf8)
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func settings() throws -> SampleSettings {
        try SampleSettings.read(database: url, scopes: [.global, .device, host, page])
    }

    func write(_ operation: PreferenceOperation) throws -> SampleWrite {
        try SampleWrite.apply(operation, database: url, scopes: [.global, .device, host, page])
    }

    func command(target: PreferenceTarget, value: PreferenceValue, revision: Int, id: UUID) -> PreferenceOperation {
        PreferenceOperation(
            version: 1,
            operationID: id.uuidString,
            baseRevision: revision,
            target: target,
            action: .edit,
            edits: ["link": value]
        )
    }

    func commit(
        _ scope: PreferenceScope,
        _ edits: [String: PreferenceValue],
        verifiedDomains: Set<PreferenceScope> = []
    ) throws -> PreferenceSnapshot {
        let connection = try PreferenceStore.open(at: url, verifiedDomains: verifiedDomains)
        let current = try connection.read(scope)
        return try connection.apply(PreferenceOperation(
            version: 1,
            operationID: UUID().uuidString,
            baseRevision: current.revision,
            target: PreferenceTarget(scope: scope, expected: current.incarnation),
            action: .edit,
            edits: edits
        ))
    }
}
