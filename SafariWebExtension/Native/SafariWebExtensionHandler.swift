import Foundation

/// Reject requests without reading their payload until native messaging is available.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        context.cancelRequest(withError: CocoaError(.featureUnsupported))
    }
}
