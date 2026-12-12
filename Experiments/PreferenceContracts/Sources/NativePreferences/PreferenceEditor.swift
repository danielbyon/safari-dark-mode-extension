import ComposableArchitecture
import Foundation
import PreferenceStore

/// Edits one appearance field in the containing app. A draft keeps the scope incarnation and
/// revision the user saw. The preview can follow newer saved values while the draft stays open.
@Reducer
struct PreferenceEditor {
    /// Fields the native editor lets users change, using their version-one store keys.
    enum EditableField: String, CaseIterable, Hashable, Sendable {
        case theme
        case mode
        case background
        case text
        case link
        case brightness
        case contrast
        case saturation
        case warmth
        case imageDimming
    }

    struct Draft: Equatable, Sendable {
        var target: PreferenceTarget
        var baseRevision: Int
        var fields: [EditableField: PreferenceValue]

        /// Converts editor fields to the key format used by version-one store operations.
        var operationEdits: [String: PreferenceValue] {
            Dictionary(uniqueKeysWithValues: fields.map { ($0.key.rawValue, $0.value) })
        }

        var link: PreferenceValue {
            get { fields[.link] ?? .null }
            set { fields[.link] = newValue }
        }

        init(target: PreferenceTarget, baseRevision: Int, link: PreferenceValue) {
            self.init(target: target, baseRevision: baseRevision, fields: [.link: link])
        }

        init(target: PreferenceTarget, baseRevision: Int, fields: [EditableField: PreferenceValue]) {
            self.target = target
            self.baseRevision = baseRevision
            self.fields = fields
        }
    }

    enum Destination { case selected, global }
    enum ReadError: Error { case unavailable }
    enum Refresh: Equatable {
        case ready
        case loading(UUID)
        case failed
    }

    enum WriteError: Error, Equatable {
        case conflict
        case invalidName
        case duplicateName
        case themeRetired
        case invalidReceipt
        case storeFailure

        init(_ error: Error) {
            switch error as? PreferenceStoreError {
            case .staleFields,
                 .targetChanged:
                self = .conflict
            case .duplicateThemeName:
                self = .duplicateName
            case .themeRetired:
                self = .themeRetired
            default:
                self = .storeFailure
            }
        }

        static func catalog(_ error: Error, hasName: Bool) -> Self {
            switch error as? PreferenceStoreError {
            case .staleFields,
                 .targetChanged:
                return .conflict
            case .duplicateThemeName:
                return .duplicateName
            case .themeRetired:
                return .themeRetired
            case .invalidOperation where hasName:
                return .invalidName
            default:
                return .storeFailure
            }
        }
    }

    enum Submission: Equatable {
        case idle
        case saving(PreferenceOperation, draftChanged: Bool)
        case failed(PreferenceOperation, WriteError)

        var isSaving: Bool {
            if case .saving = self {
                return true
            }
            return false
        }
    }

    enum CatalogSubmission: Equatable {
        case idle
        case saving(ThemeCatalogOperation)
        case failed(ThemeCatalogOperation, WriteError)

        var isSaving: Bool {
            if case .saving = self {
                return true
            }
            return false
        }
    }

    @ObservableState
    struct State: Equatable {
        var selected: PreferenceScope
        var saved: SampleSettings
        var draft: Draft?
        var submission: Submission = .idle
        var catalogSubmission: CatalogSubmission = .idle
        var catalogName = ""
        var editGeneration = 0
        var refresh = Refresh.ready

        mutating func draftDidChange() {
            editGeneration += 1
            if case let .saving(operation, _) = submission {
                submission = .saving(operation, draftChanged: true)
            } else {
                submission = .idle
            }
        }
    }

    enum Action {
        case linkEdited(PreferenceValue)
        case fieldEdited(EditableField, PreferenceValue)
        case catalogNameEdited(String)
        case catalogTapped(themeID: String, action: ThemeCatalogAction)
        case catalogWriteFinished(String, Result<SampleCatalogWrite, WriteError>)
        case scopeSelected(PreferenceScope)
        case discardTapped(Int)
        case refreshTapped
        case readFinished(UUID, Result<SampleSettings, ReadError>)
        case saveTapped(Destination)
        case writeFinished(String, Result<SampleWrite, WriteError>)
    }

    @Dependency(\.uuid)
    var uuid
    let read: @Sendable () async throws -> SampleSettings
    let write: @Sendable (PreferenceOperation) throws -> SampleWrite
    let catalogWrite: @Sendable (ThemeCatalogOperation) throws -> SampleCatalogWrite

    init(
        read: @escaping @Sendable () async throws -> SampleSettings,
        write: @escaping @Sendable (PreferenceOperation) throws -> SampleWrite,
        catalogWrite: @escaping @Sendable (ThemeCatalogOperation) throws -> SampleCatalogWrite = { _ in
            throw ReadError.unavailable
        }
    ) {
        self.read = read
        self.write = write
        self.catalogWrite = catalogWrite
    }

    private func reload(_ state: inout State) -> Effect<Action> {
        let requestID = uuid()
        let startingRevision = state.saved.revision
        state.refresh = .loading(requestID)
        return .run { [read] send in
            do {
                let latest = try await read()
                // A replacement database can reopen at revision zero while the editor still has an older file's rows.
                guard latest.revision >= startingRevision else {
                    throw ReadError.unavailable
                }

                await send(.readFinished(requestID, .success(latest)))
            } catch {
                await send(.readFinished(requestID, .failure(.unavailable)))
            }
        }
    }

    private func edit(_ state: inout State, field: EditableField, value: PreferenceValue) -> Effect<Action> {
        guard let target = state.saved.target(state.selected),
              PreferenceOperation.accepts(field.rawValue, value: value, at: target.scope.kind)
        else {
            return .none
        }

        if state.draft == nil {
            state.draft = Draft(target: target, baseRevision: state.saved.revision, fields: [field: value])
        } else {
            state.draft?.fields[field] = value
        }
        state.draftDidChange()
        return .none
    }

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .linkEdited(link):
                return edit(&state, field: .link, value: link)

            case let .fieldEdited(field, value):
                return edit(&state, field: field, value: value)

            case let .catalogNameEdited(name):
                state.catalogName = name

            case let .catalogTapped(themeID, action):
                guard !state.catalogSubmission.isSaving else {
                    return .none
                }

                let operation: ThemeCatalogOperation
                if case let .failed(previous, _) = state.catalogSubmission,
                   PreferenceScope.themeIDsMatch(previous.themeID, themeID),
                   previous.action == action,
                   previous.baseRevision == state.saved.revision {
                    operation = previous
                } else {
                    operation = ThemeCatalogOperation(
                        operationID: uuid().uuidString,
                        baseRevision: state.saved.revision,
                        themeID: themeID,
                        action: action
                    )
                }
                state.catalogSubmission = .saving(operation)
                let hasName: Bool
                switch action {
                case .create,
                     .duplicate,
                     .rename:
                    hasName = true
                case .delete:
                    hasName = false
                }
                return .run { [catalogWrite] send in
                    let result = Result { try catalogWrite(operation) }
                        .mapError { WriteError.catalog($0, hasName: hasName) }
                    await send(.catalogWriteFinished(operation.operationID, result))
                }

            case let .catalogWriteFinished(id, result):
                guard case let .saving(operation) = state.catalogSubmission,
                      operation.operationID == id else {
                    return .none
                }

                switch result {
                case let .failure(error):
                    state.catalogSubmission = .failed(operation, error)
                case let .success(write):
                    let receipt = write.receipt
                    guard receipt.operationID == id,
                          PreferenceScope.themeIDsMatch(receipt.themeID, operation.themeID),
                          receipt.revision > operation.baseRevision,
                          write.settings.revision >= receipt.revision,
                          write.settings.catalog.revision == write.settings.revision
                    else {
                        state.catalogSubmission = .failed(operation, .invalidReceipt)
                        return .none
                    }

                    if write.settings.revision >= state.saved.revision {
                        state.saved = write.settings
                    }
                    if case let .delete(replacement) = operation.action,
                       state.selected.kind == .theme,
                       PreferenceScope.themeIDsMatch(state.selected.themeID ?? "", operation.themeID) {
                        if case let .replace(with: replacementID) = replacement,
                           let replacementScope = try? PreferenceScope(kind: .theme, themeID: replacementID),
                           write.settings.target(replacementScope) != nil {
                            state.selected = replacementScope
                        } else {
                            state.selected = .global
                        }
                        state.draft = nil
                        state.draftDidChange()
                    }
                    state.catalogSubmission = .idle
                }

            case let .scopeSelected(scope):
                guard state.selected != scope, let target = state.saved.target(scope) else {
                    return .none
                }

                let revision = state.saved.revision
                state.selected = scope
                state.draft?.target = target
                state.draft?.baseRevision = revision
                state.draftDidChange()

            case let .discardTapped(generation):
                guard generation == state.editGeneration, state.draft != nil else {
                    return .none
                }

                // Retire the displayed draft now. The pending read may finish after the next edit.
                state.draft = nil
                state.draftDidChange()
                return reload(&state)

            case .refreshTapped:
                return reload(&state)

            case let .readFinished(requestID, result):
                guard state.refresh == .loading(requestID) else {
                    return .none
                }

                switch result {
                case let .success(latest):
                    if latest.revision >= state.saved.revision {
                        state.saved = latest
                    }
                    state.refresh = .ready
                case .failure:
                    state.refresh = .failed
                }

            case let .saveTapped(destination):
                guard let draft = state.draft, !state.submission.isSaving,
                      let target = destination == .global ? state.saved.target(.global) : draft.target
                else {
                    return .none
                }

                let edits = draft.operationEdits
                let operation: PreferenceOperation
                if case let .failed(previous, _) = state.submission,
                   previous.target == target, previous.baseRevision == draft.baseRevision, previous.edits == edits {
                    operation = previous
                } else {
                    operation = PreferenceOperation(
                        operationID: uuid().uuidString,
                        baseRevision: draft.baseRevision,
                        target: target,
                        action: .edit,
                        edits: edits
                    )
                }
                state.submission = .saving(operation, draftChanged: false)
                return .run { [write] send in
                    let result = Result { try write(operation) }.mapError(WriteError.init)
                    await send(.writeFinished(operation.operationID, result))
                }

            case let .writeFinished(id, result):
                guard case let .saving(operation, changed) = state.submission, operation.operationID == id
                else {
                    return .none
                }

                switch result {
                case let .failure(error):
                    state.submission = .failed(operation, error)
                case let .success(write):
                    let receipt = write.receipt
                    guard receipt.version == 1, receipt.operationID == id, receipt.scope == operation.target.scope,
                          let incarnation = receipt.incarnation, !incarnation.isEmpty,
                          operation.target.expected == nil || operation.target.expected == incarnation,
                          receipt.revision > operation.baseRevision, write.settings.revision >= receipt.revision
                    else {
                        state.submission = .failed(operation, .invalidReceipt)
                        return .none
                    }

                    if write.settings.revision > state.saved.revision {
                        state.saved = write.settings
                    }
                    // A later edit keeps its own target and conflict precondition.
                    if !changed {
                        state.draft = nil
                    }
                    state.submission = .idle
                }
            }
            return .none
        }
    }
}
