import ComposableArchitecture
import PreferenceStore
import SwiftUI
import WebKit

/// A preference editor that previews link colors on a local article.
/// The supplied address selects the hostname and page rules used for the preview.
public struct PreferenceSampleView: View {
    let store: StoreOf<PreferenceEditor>
    @ObservedObject
    var sample: OfflineSample
    private let address: String
    private let scopes: [PreferenceScope]

    @State
    private var preview: PreviewResult?
    @State
    private var attempt = 0

    /// Opens the dedicated sample database and selects the hostname for editing.
    /// Pass the bytes from `Web/dist/resolver.js`. Opening throws if WebKit cannot resolve the address
    /// or the database cannot supply the global, device, hostname, and page records at one revision.
    public static func open(address: String, database: URL, resolverBytes: Data) async throws -> Self {
        let article = try OfflineSample(resolverBytes: resolverBytes)
        let host = try await article.identity(kind: "host", address: address)
        let page = try await article.identity(kind: "page", address: address)
        let previewScopes = [PreferenceScope.global, .device, host, page]
        let readSettings: @Sendable () async throws -> SampleSettings = {
            try await Task.detached { try SampleSettings.read(database: database, scopes: previewScopes) }.value
        }
        let settings = try await readSettings()
        let editor = Store(initialState: PreferenceEditor.State(selected: host, saved: settings)) {
            PreferenceEditor(read: readSettings) { try SampleWrite.apply($0, database: database, scopes: previewScopes)
            }
        }
        return Self(store: editor, sample: article, address: address, scopes: previewScopes)
    }

    /// Shows which rule supplies the preview's link color and lets the user save or discard the draft.
    public var body: some View {
        WithPerceptionTracking {
            let selection = store.selected
            let generation = store.editGeneration
            let input = store.refresh == .ready
                ? PreviewInput(saved: store.saved, draft: store.draft, attempt: attempt)
                : nil
            let current = preview?.input == input ? preview : nil
            let visibleLink = sample.readiness == .unavailable ? nil : current?.link
            VStack(alignment: .leading, spacing: 12) {
                Text("Appearance sample").font(.headline)
                Text(address).textSelection(.enabled)
                Picker("Edit", selection: Binding(get: { selection }, set: { store.send(.scopeSelected($0)) })) {
                    ForEach(scopes.filter { $0.kind == .host || $0.kind == .page }, id: \.self) { scope in
                        Text(scope.kind == .page ? "This page" : "This website").tag(scope)
                    }
                }
                HStack {
                    Text("Link color")
                    Button("Blue") { store.send(.linkEdited(.string("blue"))) }
                    Button("Purple") { store.send(.linkEdited(.string("purple"))) }
                    Button("Use Default") { store.send(.linkEdited(.null)) }
                }
                switch store.refresh {
                case .loading:
                    ProgressView("Reading saved settings")
                case .failed:
                    Text("Could not read the current saved settings.")
                case .ready:
                    LocalArticle(webView: sample.webView)
                        .id(ObjectIdentifier(sample.webView))
                        .frame(minHeight: 130)
                        .opacity(visibleLink == nil ? 0 : 1)
                        .accessibilityHidden(visibleLink == nil)
                    if let visibleLink {
                        Text("Link color \(visibleLink.color) from \(Self.label(visibleLink.source))")
                    } else if current != nil || sample.readiness == .unavailable {
                        Button("Sample unavailable. Retry preview") { attempt += 1 }
                    } else {
                        ProgressView("Loading sample")
                    }
                }
                HStack {
                    Button(store.selected.kind == .page ? "Save for This Page" : "Save for This Website") {
                        store.send(.saveTapped(.selected))
                    }
                    Button("Save as Default") { store.send(.saveTapped(.global)) }
                }
                .disabled(store.draft == nil || store.submission.isSaving)
                HStack {
                    Button("Discard") { store.send(.discardTapped(generation)) }.disabled(store.draft == nil)
                    Button(store.refresh == .failed ? "Retry reading saved settings" : "Refresh saved settings") {
                        store.send(.refreshTapped)
                    }
                }
                if case let .failed(_, reason) = store.submission {
                    if reason == .conflict {
                        Text(
                            "This setting changed elsewhere. Refresh, then discard this draft to edit the current value."
                        )
                    } else {
                        Text("Save unconfirmed. Retry the save to check its result.")
                    }
                }
            }
            .padding()
            .task(id: input) {
                guard let input, input.saved == store.saved, input.draft == store.draft else {
                    return
                }

                do {
                    let resolved = try await render()
                    try Task.checkCancellation()
                    preview = PreviewResult(input: input, link: resolved)
                } catch {
                    guard !Task.isCancelled else {
                        return
                    }

                    preview = PreviewResult(input: input, link: nil)
                }
            }
            .onDisappear { store.send(.discardTapped(generation)) }
        }
    }

    /// Read the draft once so an evaluation always uses one coherent snapshot.
    func render() async throws -> SampleLink {
        guard store.refresh == .ready else {
            throw PreferenceEditor.ReadError.unavailable
        }

        let saved = store.saved
        let draft = store.draft
        let resolved = try await sample.link(address: address, saved: saved, draft: draft)
        try Task.checkCancellation()
        guard store.refresh == .ready else {
            throw PreferenceEditor.ReadError.unavailable
        }
        guard store.saved == saved, store.draft == draft else {
            throw CancellationError()
        }

        try await sample.display(title: "Field notes", linkColor: resolved.color)
        return resolved
    }

    private static func label(_ scope: PreferenceScope) -> String {
        if let host = scope.host {
            return "\(scope.kind.rawValue) \(host)\(scope.path ?? "")"
        }
        return scope.themeID.map { "theme \($0)" } ?? scope.kind.rawValue
    }

    private struct PreviewInput: Equatable {
        let saved: SampleSettings
        let draft: PreferenceEditor.Draft?
        let attempt: Int
    }

    private struct PreviewResult {
        let input: PreviewInput
        let link: SampleLink?
    }
}

#if os(macOS)
private struct LocalArticle: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context _: Context) -> WKWebView {
        webView
    }

    func updateNSView(_: WKWebView, context _: Context) {}
}
#else
private struct LocalArticle: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context _: Context) -> WKWebView {
        webView
    }

    func updateUIView(_: WKWebView, context _: Context) {}
}
#endif
