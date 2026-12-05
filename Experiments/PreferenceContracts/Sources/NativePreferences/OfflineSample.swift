import Combine
import CryptoKit
import Foundation
import WebKit

/// Runs the packaged resolver in a private JavaScript world on a single, in-memory sample page.
/// Only the app supplies the script bytes. Addresses, titles, and drafts enter WebKit as arguments.
@MainActor
final class OfflineSample: NSObject, ObservableObject, WKNavigationDelegate {
    enum Readiness { case idle, loading, ready, unavailable }

    enum Failure: Error, Equatable {
        case invalidBundle
        case invalidInput
        case unavailable
        case timedOut
    }

    private(set) var webView: WKWebView
    let resolverSHA256: String
    private let world = WKContentWorld.world(name: "PreferenceSample")
    private var startup: (navigation: WKNavigation, reply: WebKitReply<Void>)?
    private var awaitingBlank = false
    @Published
    private(set) var readiness = Readiness.idle

    init(resolverBytes: Data) throws {
        guard !resolverBytes.isEmpty, let source = String(data: resolverBytes, encoding: .utf8) else {
            throw Failure.invalidBundle
        }

        resolverSHA256 = SHA256.hash(data: resolverBytes).map { String(format: "%02x", $0) }.joined()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)
        )
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
    }

    /// Waits for both the local document and its resolver. Concurrent callers share the load.
    func prepare(timeout: Duration = .seconds(5)) async throws {
        if readiness == .ready {
            return
        }
        if let startup {
            try await startup.reply.value()
            return
        }
        let reply = WebKitReply<Void>(timeout: timeout)
        readiness = .loading
        awaitingBlank = true
        guard let navigation = webView.loadHTMLString(Self.document, baseURL: nil) else {
            awaitingBlank = false
            readiness = .unavailable
            throw Failure.unavailable
        }

        startup = (navigation, reply)
        defer {
            startup = nil
            awaitingBlank = false
        }
        do {
            try await reply.value()
        } catch {
            replaceWebView()
            throw error
        }
    }

    /// Returns the resolver's JSON result without changing the sample, the draft, or the native store.
    func evaluate(_ input: Data) async throws -> Data {
        guard let payload = String(data: input, encoding: .utf8),
              (try? JSONSerialization.jsonObject(with: input, options: .fragmentsAllowed)) != nil
        else {
            throw Failure.invalidInput
        }

        try await prepare()
        let result = try await call(
            "return JSON.stringify(await globalThis.PreferenceResolver.evaluate(JSON.parse(payload)));",
            arguments: ["payload": payload]
        )
        return Data(result.utf8)
    }

    /// Applies the resolved link color to one illustrative article. The title is plain text.
    func display(title: String, linkColor: String) async throws {
        try await prepare()
        try Task.checkCancellation()
        _ = try await call(
            """
            document.querySelector('h1').textContent = title;
            const link = document.querySelector('#sample-link');
            link.style.color = '';
            link.style.color = color;
            return 'shown';
            """,
            arguments: ["title": title, "color": linkColor]
        )
    }

    private func call(_ script: String, arguments: [String: Any]) async throws -> String {
        let reply = WebKitReply<String>(timeout: .seconds(5))
        let view = webView
        view.callAsyncJavaScript(script, arguments: arguments, in: nil, in: world) { result in
            reply.finish(result.flatMap { value in
                guard let text = value as? String else {
                    return .failure(Failure.unavailable)
                }

                return .success(text)
            })
        }
        do {
            return try await reply.value()
        } catch Failure.timedOut {
            if webView === view {
                replaceWebView()
            }
            throw Failure.timedOut
        }
    }

    /// A cancelled provisional load can still deliver policy callbacks. A fresh view gives a retry
    /// its own navigation and JavaScript world, even when the old content process stops responding.
    private func replaceWebView() {
        let previous = webView
        webView = WKWebView(frame: .zero, configuration: previous.configuration)
        webView.navigationDelegate = self
        readiness = .unavailable
        previous.stopLoading()
    }

    static func permitsNavigation(_ url: URL?, initialLoad: Bool, mainFrame: Bool) -> Bool {
        initialLoad && mainFrame && url?.absoluteString == "about:blank"
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === self.webView else {
            return .cancel
        }

        let allowed = Self.permitsNavigation(
            action.request.url,
            initialLoad: awaitingBlank,
            mainFrame: action.targetFrame?.isMainFrame == true
        )
        if allowed {
            awaitingBlank = false
        }
        return allowed ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard let startup, startup.navigation === navigation else {
            return
        }

        webView.callAsyncJavaScript(
            "return typeof globalThis.PreferenceResolver?.evaluate === 'function';",
            in: nil,
            in: world
        ) { [weak self] result in
            guard self?.startup?.navigation === navigation else {
                return
            }

            switch result {
            case let .success(value) where value as? Bool == true:
                if startup.reply.finish(.success(())) {
                    self?.readiness = .ready
                }
            case .success:
                startup.reply.finish(.failure(Failure.invalidBundle))
            case let .failure(error):
                startup.reply.finish(.failure(error))
            }
        }
    }

    func webView(_: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        if startup?.navigation === navigation {
            startup?.reply.finish(.failure(error))
        }
    }

    func webView(_: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        if startup?.navigation === navigation {
            startup?.reply.finish(.failure(error))
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else {
            return
        }

        if let startup {
            readiness = .unavailable
            startup.reply.finish(.failure(Failure.unavailable))
        } else {
            replaceWebView()
        }
    }

    private static let document = """
    <!doctype html><html lang="en"><head><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>body { font: 1rem system-ui; margin: 1.5rem; } #sample-link { text-decoration: underline; }</style>
    </head><body><article><h1>Field notes</h1><p>Reading by the water.</p>
    <p><span id="sample-link">Explore the shoreline</span></p></article></body></html>
    """
}

/// WebKit callbacks can arrive after a deadline or a reload. The first result completes every waiter.
@MainActor
private final class WebKitReply<Value: Sendable> {
    private var result: Result<Value, Error>?
    private var waiters: [CheckedContinuation<Value, Error>] = []
    private var timer: Task<Void, Never>?

    init(timeout: Duration) {
        timer = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finish(.failure(OfflineSample.Failure.timedOut))
        }
    }

    func value() async throws -> Value {
        if let result {
            return try result.get()
        }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    @discardableResult
    func finish(_ outcome: Result<Value, Error>) -> Bool {
        guard result == nil else {
            return false
        }

        result = outcome
        timer?.cancel()
        for waiter in waiters {
            waiter.resume(with: outcome)
        }
        waiters.removeAll()
        return true
    }
}
