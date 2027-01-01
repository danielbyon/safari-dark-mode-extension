import Foundation
import PreferencePersistence
import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    #if DEBUG
    private let nativeAccessReceiverID = UUID()
    private let developmentNativeAccessProvider = DevelopmentNativeAccessProvider(initialScenario: .unavailable)
    #endif

    func beginRequest(with context: NSExtensionContext) {
        let request: ExtensionMessageRequest
        do {
            request = try decodeRequest(from: context.inputItems)
            guard SafariNativeMessageAdmission.allows(request) else {
                throw SafariWebExtensionHandlerError.unverifiedCaller
            }
        } catch {
            context.cancelRequest(withError: error)
            return
        }

        #if DEBUG
        if request.operation == "access" {
            let contextHandoff = ExtensionRequestContextHandoff(consume context)
            dispatchDevelopmentAccess(
                request,
                receiverID: nativeAccessReceiverID,
                using: developmentNativeAccessProvider,
                context: contextHandoff
            )
            return
        }
        #endif

        dispatchSynchronousRequest(request, context: context)
    }

    private func decodeRequest(from inputItems: [Any]) throws -> ExtensionMessageRequest {
        guard let item = inputItems.first as? NSExtensionItem,
              let message = item.userInfo?[SFExtensionMessageKey] as? [String: Any]
        else {
            throw SafariWebExtensionHandlerError.missingMessage
        }

        let data = try JSONSerialization.data(withJSONObject: message)
        return try JSONDecoder().decode(ExtensionMessageRequest.self, from: data)
    }
}

/// Completes a native message request with its encoded response.
private func completeExtensionRequest(_ responseData: Data, context: NSExtensionContext) throws {
    guard let responsePayload = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
        throw SafariWebExtensionHandlerError.invalidResponse
    }

    let responseItem = NSExtensionItem()
    responseItem.userInfo = [SFExtensionMessageKey: responsePayload]
    context.completeRequest(returningItems: [responseItem], completionHandler: nil)
}

#if DEBUG
/// Keeps one request context in the task that finishes its asynchronous read.
///
/// `NSExtensionContext` is not marked `Sendable`. The handler consumes its
/// reference after decoding and admission, then captures this holder in one
/// task. That task makes the request's only terminal call: complete on a valid
/// response or cancel on failure. No other code accesses the context afterward.
/// Apple demonstrates this async completion flow in WWDC26 session 216 at
/// 23:55–24:25: https://developer.apple.com/videos/play/wwdc2026/216/.
private final class ExtensionRequestContextHandoff: @unchecked Sendable {
    private let context: NSExtensionContext

    init(_ context: consuming NSExtensionContext) {
        self.context = consume context
    }

    func complete(_ responseData: Data) throws {
        try completeExtensionRequest(responseData, context: context)
    }

    func cancel(_ error: any Error) {
        context.cancelRequest(withError: error)
    }
}
#endif

/// Handles preference messages synchronously and consumes the request context.
private func dispatchSynchronousRequest(
    _ request: ExtensionMessageRequest,
    context: NSExtensionContext
) {
    do {
        let preferences: any PreferenceMessagePort
        let groupIdentifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? ""
        switch request.operation {
        case "savePopup":
            preferences = try AppGroupPreferenceStore.openPopupWriter(groupIdentifier: groupIdentifier)
        case "readCommittedAppearance":
            preferences = try AppGroupPreferenceStore.openAppearanceReader(groupIdentifier: groupIdentifier)
        case "read":
            preferences = try AppGroupPreferenceStore.openPauseReader(groupIdentifier: groupIdentifier)
        default:
            preferences = UnavailablePreferenceMessagePort()
        }

        let dispatcher = ExtensionMessageDispatcher(preferences: preferences)
        let response = dispatcher.dispatch(request)
        let responseData = try JSONEncoder().encode(response)
        try completeExtensionRequest(responseData, context: context)
    } catch {
        context.cancelRequest(withError: error)
    }
}

#if DEBUG
/// Transfers one access request context to its asynchronous native response.
private func dispatchDevelopmentAccess(
    _ request: ExtensionMessageRequest,
    receiverID: UUID,
    using provider: any NativeAccessProvider,
    context: ExtensionRequestContextHandoff
) {
    Task {
        do {
            let access = await ExtensionMessageDispatcher.readDevelopmentAccess(
                request,
                receiverID: receiverID,
                using: provider
            )
            let responseData: Data
            if let access {
                responseData = try JSONEncoder().encode(access.result)
            } else {
                let dispatcher = ExtensionMessageDispatcher(preferences: UnavailablePreferenceMessagePort())
                responseData = try JSONEncoder().encode(dispatcher.dispatch(request))
            }
            try context.complete(responseData)
        } catch {
            context.cancel(error)
        }
    }
}
#endif

private struct UnavailablePreferenceMessagePort: PreferenceMessagePort {
    func read(_: PreferenceScope) throws -> PreferenceSnapshot {
        throw SafariWebExtensionHandlerError.unverifiedCaller
    }

    func apply(_: PreferenceOperation) throws -> PreferenceSnapshot {
        throw SafariWebExtensionHandlerError.unverifiedCaller
    }
}

private enum SafariWebExtensionHandlerError: Error {
    case missingMessage
    case invalidResponse
    case unverifiedCaller
}
