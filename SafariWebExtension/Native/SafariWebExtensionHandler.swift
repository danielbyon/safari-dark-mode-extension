import Foundation
import PreferencePersistence
import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        do {
            let request = try decodeRequest(from: context.inputItems)
            guard SafariNativeMessageAdmission.allows(request) else {
                throw SafariWebExtensionHandlerError.unverifiedCaller
            }

            let preferences: any PreferenceMessagePort
            if request.operation == "read" || request.operation == "readCommittedAppearance" {
                let groupIdentifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? ""
                if request.operation == "readCommittedAppearance" {
                    preferences = try AppGroupPreferenceStore.openAppearanceReader(groupIdentifier: groupIdentifier)
                } else {
                    preferences = try AppGroupPreferenceStore.openPauseReader(groupIdentifier: groupIdentifier)
                }
            } else {
                preferences = UnavailablePreferenceMessagePort()
            }

            let dispatcher = ExtensionMessageDispatcher(preferences: preferences)
            let response = dispatcher.dispatch(request)
            let responseData = try JSONEncoder().encode(response)
            guard let responsePayload = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
                throw SafariWebExtensionHandlerError.invalidResponse
            }

            let responseItem = NSExtensionItem()
            responseItem.userInfo = [SFExtensionMessageKey: responsePayload]
            context.completeRequest(returningItems: [responseItem], completionHandler: nil)
        } catch {
            context.cancelRequest(withError: error)
        }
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
