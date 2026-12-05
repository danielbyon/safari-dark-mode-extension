import ComposableArchitecture
import Foundation
import PreferenceStore

/// Edits one appearance field in the containing app. A draft keeps the scope incarnation and
/// revision the user saw. The preview can follow newer saved values while the draft stays open.
@Reducer
struct PreferenceEditor {
    struct Draft: Equatable, Sendable {
        var target: PreferenceTarget
        var baseRevision: Int
        var link: PreferenceValue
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
        case invalidReceipt
        case storeFailure

        init(_ error: Error) {
            switch error as? PreferenceStoreError {
            case .staleFields,
                 .targetChanged:
                self = .conflict
            default:
                self = .storeFailure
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

    @ObservableState
    struct State: Equatable {
        var selected: PreferenceScope
        var saved: SampleSettings
        var draft: Draft?
        var submission: Submission = .idle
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

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .linkEdited(link):
                guard let target = state.saved.target(state.selected) else {
                    return .none
                }

                if state.draft == nil {
                    state.draft = Draft(target: target, baseRevision: state.saved.revision, link: link)
                } else {
                    state.draft?.link = link
                }
                state.draftDidChange()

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

                let edits = ["link": draft.link]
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
