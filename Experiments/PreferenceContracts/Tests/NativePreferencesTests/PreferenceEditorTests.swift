import ComposableArchitecture
import Foundation
import PreferenceStore
import XCTest
@testable import NativePreferences

@MainActor
final class PreferenceEditorTests: XCTestCase {
    private let id = UUID(1)

    func testRepeatedDiscardAtSameGenerationStartsOneReload() async throws {
        let db = try SampleDatabase()
        _ = try db.commit(db.host, ["link": .string("blue")])
        let saved = try db.settings()
        let draft = try PreferenceEditor.Draft(
            target: XCTUnwrap(saved.target(db.host)),
            baseRevision: saved.revision,
            link: .string("yellow")
        )
        let (gate, release) = AsyncStream<Void>.makeStream()
        _ = try db.commit(db.page, ["link": .string("green")])
        let latest = try db.settings()
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved, draft: draft)) {
            PreferenceEditor(read: {
                for await _ in gate {}
                return latest
            }, write: db.write)
        } withDependencies: { $0.uuid = .incrementing }

        await store.send(.discardTapped(0)) {
            $0.draft = nil
            $0.editGeneration = 1
            $0.refresh = .loading(UUID(0))
        }
        await store.send(.discardTapped(0))
        release.finish()
        await store.receive(\.readFinished) {
            $0.saved = latest
            $0.refresh = .ready
        }
        XCTAssertEqual(store.state.saved.revision, latest.revision)
        XCTAssertNil(store.state.draft)
    }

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

    func testIndependentAppearanceFieldsSaveTogetherInOneVersionOneOperation() async throws {
        let db = try SampleDatabase()
        let saved = try db.settings()
        let target = try XCTUnwrap(saved.target(db.host))
        let fields: [PreferenceEditor.EditableField: PreferenceValue] = [
            .background: .string("#203040"),
            .brightness: .number(85),
        ]
        let edits = Dictionary(uniqueKeysWithValues: fields.map { ($0.key.rawValue, $0.value) })
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write)
        } withDependencies: { $0.uuid = .constant(id) }

        await store.send(.fieldEdited(.brightness, .number(85))) {
            $0.draft = PreferenceEditor.Draft(target: target, baseRevision: saved.revision, fields: [
                .brightness: .number(85),
            ])
            $0.editGeneration = 1
        }
        await store.send(.fieldEdited(.background, .string("#203040"))) {
            $0.draft?.fields = fields
            $0.editGeneration = 2
        }

        let operation = PreferenceOperation(
            operationID: id.uuidString,
            baseRevision: saved.revision,
            target: target,
            action: .edit,
            edits: edits
        )
        await store.send(.saveTapped(.selected)) {
            $0.submission = .saving(operation, draftChanged: false)
        }
        await store.receive(\.writeFinished) {
            $0.saved = try db.settings()
            $0.draft = nil
            $0.submission = .idle
        }

        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(db.host).fields, edits)
    }

    func testRecoveryUseDefaultRemovesOnlyTheSelectedColorOverride() async throws {
        let db = try SampleDatabase()
        _ = try db.commit(db.host, [
            "background": .string("#101010"),
            "text": .string("#222222"),
            "link": .string("#0066cc"),
            "brightness": .number(100),
        ])
        let saved = try db.settings()
        let target = try XCTUnwrap(saved.target(db.host))
        let operation = PreferenceOperation(
            operationID: id.uuidString,
            baseRevision: saved.revision,
            target: target,
            action: .edit,
            edits: ["text": .null]
        )
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write)
        } withDependencies: { $0.uuid = .constant(id) }

        await store.send(.fieldEdited(.text, .null)) {
            $0.draft = PreferenceEditor.Draft(target: target, baseRevision: saved.revision, fields: [.text: .null])
            $0.editGeneration = 1
        }
        await store.send(.saveTapped(.selected)) {
            $0.submission = .saving(operation, draftChanged: false)
        }
        await store.receive(\.writeFinished) {
            $0.saved = try db.settings()
            $0.draft = nil
            $0.submission = .idle
        }

        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(db.host).fields, [
            "background": .string("#101010"),
            "link": .string("#0066cc"),
            "brightness": .number(100),
        ])
    }

    func testCatalogCreateUsesItsOwnReceiptAndRefreshesAppearanceScopes() async throws {
        let db = try SampleDatabase()
        let saved = try db.settings()
        let operation = ThemeCatalogOperation(
            operationID: id.uuidString,
            baseRevision: saved.revision,
            themeID: "native-custom",
            action: .create(name: "Night Coast", appearance: ["background": .string("#182630")])
        )
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write, catalogWrite: db.catalogWrite)
        } withDependencies: { $0.uuid = .constant(id) }

        await store.send(.catalogTapped(themeID: operation.themeID, action: operation.action)) {
            $0.catalogSubmission = .saving(operation)
        }
        await store.receive(\.catalogWriteFinished) {
            $0.saved = try db.settings()
            $0.catalogSubmission = .idle
        }

        let theme = try PreferenceScope(kind: .theme, themeID: operation.themeID)
        XCTAssertEqual(store.state.saved.catalog.themes.first?.requestedName, "Night Coast")
        XCTAssertEqual(
            store.state.saved.target(theme)?.expected,
            try PreferenceStore.open(at: db.url).read(theme).incarnation
        )
        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(theme).fields, ["background": .string("#182630")])
    }

    func testCatalogDeleteRetargetsAnEditorClosedOverTheRetiredTheme() async throws {
        let db = try SampleDatabase()
        let firstID = "native-first"
        let replacementID = "native-replacement"
        let created = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: 0,
            themeID: firstID,
            action: .create(name: "First", appearance: ["background": .string("#101820")])
        ))
        _ = try db.catalogWrite(ThemeCatalogOperation(
            operationID: UUID().uuidString,
            baseRevision: created.settings.revision,
            themeID: replacementID,
            action: .create(name: "Replacement", appearance: ["background": .string("#182430")])
        ))
        let saved = try db.settings()
        let retiredScope = try PreferenceScope(kind: .theme, themeID: firstID)
        let replacementScope = try PreferenceScope(kind: .theme, themeID: replacementID)
        let operationID = id.uuidString
        let store = TestStore(initialState: PreferenceEditor.State(selected: retiredScope, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write, catalogWrite: db.catalogWrite)
        } withDependencies: { $0.uuid = .constant(id) }
        let action = ThemeCatalogAction.delete(replacement: .replace(with: replacementID))

        await store.send(.catalogTapped(themeID: firstID, action: action)) {
            $0.catalogSubmission = .saving(ThemeCatalogOperation(
                operationID: operationID,
                baseRevision: saved.revision,
                themeID: firstID,
                action: action
            ))
        }
        await store.receive(\.catalogWriteFinished) {
            $0.saved = try db.settings()
            $0.selected = replacementScope
            $0.editGeneration = 1
            $0.catalogSubmission = .idle
        }

        XCTAssertNotNil(store.state.saved.target(replacementScope))
        XCTAssertNil(store.state.saved.target(retiredScope))
    }

    func testDeletingByteDistinctThemeDoesNotRetargetTheSelectedTheme() async throws {
        let db = try SampleDatabase()
        let selectedID = "\u{00E9}"
        let deletedID = "e\u{0301}"
        let selectedScope = try PreferenceScope(kind: .theme, themeID: selectedID)
        let created = try db.catalogWrite(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000041",
            baseRevision: 0,
            themeID: selectedID,
            action: .create(name: "Selected", appearance: [:])
        ))
        _ = try db.catalogWrite(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000042",
            baseRevision: created.settings.revision,
            themeID: deletedID,
            action: .create(name: "Deleted", appearance: [:])
        ))
        let saved = try db.settings()
        let action = ThemeCatalogAction.delete(replacement: .inherit)
        let operationID = UUID()
        let store = TestStore(initialState: PreferenceEditor.State(selected: selectedScope, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write, catalogWrite: db.catalogWrite)
        } withDependencies: { $0.uuid = .constant(operationID) }

        await store.send(.catalogTapped(themeID: deletedID, action: action)) {
            $0.catalogSubmission = .saving(ThemeCatalogOperation(
                operationID: operationID.uuidString,
                baseRevision: saved.revision,
                themeID: deletedID,
                action: action
            ))
        }
        await store.receive(\.catalogWriteFinished) {
            $0.saved = try db.settings()
            $0.catalogSubmission = .idle
        }

        XCTAssertEqual(store.state.selected, selectedScope)
    }

    func testRetryDoesNotReuseCatalogOperationForByteDistinctThemeID() async throws {
        let db = try SampleDatabase()
        let saved = try db.settings()
        let previousID = "\u{00E9}"
        let retriedID = "e\u{0301}"
        let action = ThemeCatalogAction.rename(name: "Renamed")
        let previous = ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000043",
            baseRevision: saved.revision,
            themeID: previousID,
            action: action
        )
        let retryOperationID = UUID()
        let expectedRetry = ThemeCatalogOperation(
            operationID: retryOperationID.uuidString,
            baseRevision: saved.revision,
            themeID: retriedID,
            action: action
        )
        let store = TestStore(initialState: PreferenceEditor.State(
            selected: db.host,
            saved: saved,
            catalogSubmission: .failed(previous, .storeFailure)
        )) {
            PreferenceEditor(
                read: db.settings,
                write: db.write,
                catalogWrite: { _ in throw PreferenceStoreError.themeRetired }
            )
        } withDependencies: { $0.uuid = .constant(retryOperationID) }

        await store.send(.catalogTapped(themeID: retriedID, action: action)) {
            $0.catalogSubmission = .saving(expectedRetry)
        }
        await store.receive(\.catalogWriteFinished) {
            $0.catalogSubmission = .failed(expectedRetry, .themeRetired)
        }
    }

    func testCatalogReceiptRequiresByteExactThemeID() async throws {
        let db = try SampleDatabase()
        let themeID = "\u{00E9}"
        let alternateEncoding = "e\u{0301}"
        let created = try db.catalogWrite(ThemeCatalogOperation(
            operationID: "10000000-0000-4000-8000-000000000044",
            baseRevision: 0,
            themeID: themeID,
            action: .create(name: "Selected", appearance: [:])
        ))
        let saved = created.settings
        let retryOperationID = UUID()
        let action = ThemeCatalogAction.rename(name: "Renamed")
        let expected = ThemeCatalogOperation(
            operationID: retryOperationID.uuidString,
            baseRevision: saved.revision,
            themeID: themeID,
            action: action
        )
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write, catalogWrite: { operation in
                let committed = try db.catalogWrite(operation)
                let receipt = ThemeCatalogReceipt(
                    operationID: committed.receipt.operationID,
                    revision: committed.receipt.revision,
                    themeID: alternateEncoding
                )
                return SampleCatalogWrite(receipt: receipt, settings: committed.settings)
            })
        } withDependencies: { $0.uuid = .constant(retryOperationID) }

        await store.send(.catalogTapped(themeID: themeID, action: action)) {
            $0.catalogSubmission = .saving(expected)
        }
        await store.receive(\.catalogWriteFinished) {
            $0.catalogSubmission = .failed(expected, .invalidReceipt)
        }

        XCTAssertEqual(store.state.saved, saved)
    }

    func testFieldEditRejectsAValueThatDoesNotMatchItsField() async throws {
        let db = try SampleDatabase()
        let saved = try db.settings()
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write)
        }

        await store.send(.fieldEdited(.brightness, .string("100")))

        XCTAssertNil(store.state.draft)
    }

    func testFiniteAdjustmentOutsideSliderRangeIsWrittenWithoutClamping() async throws {
        let db = try SampleDatabase()
        let saved = try db.settings()
        let target = try XCTUnwrap(saved.target(db.host))
        let store = TestStore(initialState: PreferenceEditor.State(selected: db.host, saved: saved)) {
            PreferenceEditor(read: db.settings, write: db.write)
        } withDependencies: { $0.uuid = .constant(id) }
        let operation = PreferenceOperation(
            operationID: id.uuidString,
            baseRevision: saved.revision,
            target: target,
            action: .edit,
            edits: ["warmth": .number(275)]
        )

        await store.send(.fieldEdited(.warmth, .number(275))) {
            $0.draft = PreferenceEditor.Draft(
                target: target,
                baseRevision: saved.revision,
                fields: [.warmth: .number(275)]
            )
            $0.editGeneration = 1
        }
        await store.send(.saveTapped(.selected)) { $0.submission = .saving(operation, draftChanged: false) }
        await store.receive(\.writeFinished) {
            $0.saved = try db.settings()
            $0.draft = nil
            $0.submission = .idle
        }

        XCTAssertEqual(try PreferenceStore.open(at: db.url).read(db.host).fields["warmth"], .number(275))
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

    func catalogWrite(_ operation: ThemeCatalogOperation) throws -> SampleCatalogWrite {
        try SampleCatalogWrite.apply(operation, database: url, scopes: [.global, .device, host, page])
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
