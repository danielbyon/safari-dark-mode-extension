import Combine
import CryptoKit
import Foundation
import WebKit

/// Runs the packaged resolver and renderer in an isolated world on one in-memory sample page.
/// The host supplies the script bytes; addresses, titles, and drafts enter WebKit as arguments.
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
    private let hasRenderer: Bool
    private var startup: (navigation: WKNavigation, reply: WebKitReply<Void>)?
    private var awaitingBlank = false
    @Published
    private(set) var readiness = Readiness.idle

    init(
        resolverBytes: Data,
        rendererScripts: [Data] = [],
        inlineStyleBridgeBytes: Data? = nil
    ) throws {
        guard !resolverBytes.isEmpty, let source = String(data: resolverBytes, encoding: .utf8) else {
            throw Failure.invalidBundle
        }
        guard rendererScripts.allSatisfy({ !$0.isEmpty && String(data: $0, encoding: .utf8) != nil }) else {
            throw Failure.invalidBundle
        }

        if let inlineStyleBridgeBytes,
           inlineStyleBridgeBytes.isEmpty || String(data: inlineStyleBridgeBytes, encoding: .utf8) == nil {
            throw Failure.invalidBundle
        }

        resolverSHA256 = SHA256.hash(data: resolverBytes).map { String(format: "%02x", $0) }.joined()
        hasRenderer = !rendererScripts.isEmpty
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)
        )
        if let inlineStyleBridgeBytes, let bridgeSource = String(data: inlineStyleBridgeBytes, encoding: .utf8) {
            configuration.userContentController.addUserScript(
                WKUserScript(source: bridgeSource, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)
            )
        }
        for rendererScript in rendererScripts {
            guard let rendererSource = String(data: rendererScript, encoding: .utf8) else {
                throw Failure.invalidBundle
            }

            configuration.userContentController.addUserScript(
                WKUserScript(source: rendererSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)
            )
        }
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

    /// Applies one resolved appearance to the local sample and reports contrast and CSS rejections.
    func display(title: String, appearance: SampleAppearance) async throws -> SampleRenderReport {
        guard hasRenderer else {
            throw Failure.unavailable
        }

        try await prepare()
        try Task.checkCancellation()
        let projection = appearance.rendererProjection()
        let result = try await call(
            """
            document.querySelector('h1').textContent = title;
            const article = document.querySelector('article');
            const link = document.querySelector('#sample-link');
            if (![appearance.background, appearance.text, appearance.link].every(value => CSS.supports('color', value))) {
                return JSON.stringify({ error: 'invalid-render-color' });
            }
            article.dataset.mode = appearance.mode;
            const chart = document.querySelector('#sample-chart');
            const chartContext = chart.getContext('2d');
            chartContext.fillStyle = '#1c6e8c';
            chartContext.fillRect(0, 0, 80, 64);
            chartContext.fillStyle = '#f2a541';
            chartContext.fillRect(80, 0, 80, 64);
            chartContext.fillStyle = '#7c4d9e';
            chartContext.fillRect(160, 0, 80, 64);
            document.querySelector('#sample-control').focus();

            const state = globalThis.__preferenceSampleRendererState ??= {};
            state.effect?.dispose();
            if (typeof globalThis.WebsiteRenderer?.createAppearanceEffect !== 'function' ||
                typeof globalThis.DarkReader?.enable !== 'function') {
                return JSON.stringify({ error: 'renderer-unavailable' });
            }
            state.effect = globalThis.WebsiteRenderer.createAppearanceEffect({
                document,
                renderer: globalThis.DarkReader,
                appearance,
                url: 'https://example.com/appearance-sample',
                isCurrent: () => true,
            });

            const unsupportedTransformFields = new Set(appearance.unsupportedTransformFields);
            const filters = [
                ['brightness', `brightness(${appearance.brightness / 100})`],
                ['contrast', `contrast(${appearance.contrast / 100})`],
                ['saturation', `saturate(${appearance.saturation / 100})`],
                ['warmth', `sepia(${appearance.warmth / 100})`],
                ['imageDimming', `brightness(${1 - appearance.imageDimming / 100})`],
            ];
            for (const [field, value] of filters) {
                if (!CSS.supports('filter', value)) {
                    unsupportedTransformFields.add(field);
                }
            }

            const contrastRatios = (() => {
                const background = getComputedStyle(article).backgroundColor;
                const text = getComputedStyle(article).color;
                const linkColor = getComputedStyle(link).color;
                const articleFilter = getComputedStyle(document.documentElement).filter;
                const pixel = foreground => {
                    const source = document.createElement('canvas');
                    source.width = source.height = 1;
                    const sourceContext = source.getContext('2d');
                    if (!sourceContext) return undefined;
                    sourceContext.fillStyle = '#fff';
                    sourceContext.fillRect(0, 0, 1, 1);
                    sourceContext.fillStyle = background;
                    sourceContext.fillRect(0, 0, 1, 1);
                    sourceContext.fillStyle = foreground;
                    sourceContext.fillRect(0, 0, 1, 1);
                    const filtered = document.createElement('canvas');
                    filtered.width = filtered.height = 1;
                    const filteredContext = filtered.getContext('2d', { willReadFrequently: true });
                    if (!filteredContext) return undefined;
                    filteredContext.filter = articleFilter;
                    filteredContext.drawImage(source, 0, 0);
                    return Array.from(filteredContext.getImageData(0, 0, 1, 1).data).slice(0, 3);
                };
                const luminance = color => {
                    if (!color) return undefined;
                    const channels = color.map(channel => {
                        const value = channel / 255;
                        return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
                    });
                    return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2];
                };
                const backgroundPixel = pixel(background);
                const ratio = foreground => {
                    const foregroundLuminance = luminance(pixel(foreground));
                    const backgroundLuminance = luminance(backgroundPixel);
                    if (foregroundLuminance === undefined || backgroundLuminance === undefined) return undefined;
                    return (Math.max(foregroundLuminance, backgroundLuminance) + 0.05) /
                        (Math.min(foregroundLuminance, backgroundLuminance) + 0.05);
                };
                return {
                    text: ratio(text),
                    link: ratio(linkColor),
                };
            })();
            const availableContrastRatios = Object.fromEntries(
                Object.entries(contrastRatios).filter(([, value]) => Number.isFinite(value)),
            );
            return JSON.stringify({
                contrastRatios: availableContrastRatios,
                unsupportedTransformFields: Array.from(unsupportedTransformFields),
            });
            """,
            arguments: [
                "title": title,
                "appearance": [
                    "mode": projection.string("mode", fallback: "adaptive"),
                    "background": projection.renderedString(
                        "background",
                        fallback: projection.string("background", fallback: "#202124")
                    ),
                    "text": projection.renderedString("text", fallback: projection.string("text", fallback: "#e8eaed")),
                    "link": projection.renderedString("link", fallback: projection.string("link", fallback: "#90bfff")),
                    "brightness": projection.number("brightness", fallback: 100),
                    "contrast": projection.number("contrast", fallback: 100),
                    "saturation": projection.number("saturation", fallback: 100),
                    "warmth": projection.number("warmth", fallback: 0),
                    "imageDimming": projection.number("imageDimming", fallback: 0),
                    "unsupportedTransformFields": projection.unsupportedTransformFields.sorted(),
                ],
            ]
        )
        struct DisplayResult: Decodable {
            var error: String?
            var contrastRatios: [String: Double]?
            var unsupportedTransformFields: Set<String>?
        }
        let report = try JSONDecoder().decode(DisplayResult.self, from: Data(result.utf8))
        if report.error == "renderer-unavailable" {
            throw Failure.unavailable
        }
        guard report.error == nil else {
            throw SampleContractError.invalidAppearance
        }

        return SampleRenderReport(
            contrastRatios: report.contrastRatios ?? [:],
            unsupportedTransformFields: report.unsupportedTransformFields ?? []
        )
    }

    /// Returns the first candidate accepted by the current WebKit CSS parser.
    func firstAcceptedCSSColor(in candidates: [String]) async throws -> Int? {
        let result = try await call(
            """
            const probe = document.createElement('span').style;
            for (let index = 0; index < candidates.length; index++) {
                const value = candidates[index].trim();
                // The pinned renderer does not strip CSS comments accepted by CSS.supports.
                if (value.includes('/*') || /^(currentcolor|inherit|initial|unset|revert|revert-layer)$/i.test(value) || /var\\s*\\(/i.test(value)) continue;
                if (!CSS.supports('color', value)) continue;
                probe.color = '';
                probe.color = value;
                if (probe.color !== '') return String(index);
            }
            return '';
            """,
            arguments: ["candidates": candidates]
        )
        return result.isEmpty ? nil : Int(result)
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
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>body { font: 1rem system-ui; margin: 1.5rem; background: #f1f2f4; color: #202124; }
    article { background: #fff; color: #202124; padding: 1rem; }
    #sample-link { color: #123456; text-decoration: underline; }
    #sample-control:focus { outline: 4px solid #f2a541; outline-offset: 2px; }
    #sample-image, #sample-chart, #sample-svg { display: block; width: 15rem; height: 6rem; margin-top: 0.75rem; }
    #sample-background-content, #sample-ambiguous-background { width: 15rem; height: 4rem; margin-top: 0.75rem; background-size: cover; }
    </style>
    </head><body><article><h1>Field notes</h1><div><p>Reading by the water.</p>
    <p><a id="sample-link" href="#sample-chart">Explore the shoreline</a></p>
    <button id="sample-control" type="button">Show reading controls</button>
    <label for="sample-toggle"><input id="sample-toggle" type="checkbox" checked> Preserve chart labels</label>
    <svg id="sample-svg" role="img" aria-label="A two-color shoreline chart" viewBox="0 0 240 100">
      <rect width="240" height="100" fill="#102030"/><path d="M0 80L70 30 130 70 180 20 240 80V100H0Z" fill="#62d2ed"/>
    </svg>
    <canvas id="sample-chart" role="img" aria-label="Three-column reading chart" width="240" height="64"></canvas>
    <img id="sample-image" alt="An abstract landscape in blue and gold" src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='240' height='100'%3E%3Crect width='240' height='100' fill='%23102030'/%3E%3Cpath d='M0 80L70 30 130 70 180 20 240 80V100H0Z' fill='%2362d2ed'/%3E%3C/svg%3E">
    <div id="sample-background-content" role="img" aria-label="A shoreline photograph" style="background-image: url(data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='240' height='64'%3E%3Crect width='240' height='64' fill='%23102030'/%3E%3Ccircle cx='80' cy='32' r='24' fill='%2362d2ed'/%3C/svg%3E)"></div>
    <div id="sample-ambiguous-background" style="background-image: url(data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='240' height='64'%3E%3Crect width='240' height='64' fill='%23d9d9d9'/%3E%3C/svg%3E)"></div>
    <nav aria-label="Reading navigation"><img alt="Decorative navigation icon" width="24" height="24" src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='24' height='24'%3E%3Ccircle cx='12' cy='12' r='10' fill='%2362d2ed'/%3E%3C/svg%3E"></nav>
    <img alt="" aria-hidden="true" width="24" height="24" src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='24' height='24'%3E%3Ccircle cx='12' cy='12' r='10' fill='%23f2a541'/%3E%3C/svg%3E">
    <video id="sample-video" width="240" height="100" poster="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='240' height='100'%3E%3Crect width='240' height='100' fill='%23405060'/%3E%3Ccircle cx='120' cy='50' r='24' fill='%23fff'/%3E%3C/svg%3E"></video>
    </div></article></body></html>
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
