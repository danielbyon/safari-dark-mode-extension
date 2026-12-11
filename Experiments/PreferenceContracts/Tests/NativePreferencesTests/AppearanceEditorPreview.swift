#if os(macOS)
import SwiftUI
@testable import NativePreferences

@MainActor
private struct AppearanceEditorPreview: View {
    @State private var database: SampleDatabase?
    @State private var editor: PreferenceSampleView?
    @State private var failure: String?

    var body: some View {
        Group {
            if let editor {
                editor
            } else if let failure {
                ContentUnavailableView("Appearance preview unavailable", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                ProgressView("Opening appearance editor")
            }
        }
        .task {
            guard editor == nil, failure == nil else { return }
            do {
                let database = try SampleDatabase()
                self.database = database
                editor = try await PreferenceSampleView.open(
                    address: "https://example.com/docs",
                    database: database.url,
                    resolverBytes: ResolverFixtures.bundle(),
                    rendererScripts: try RendererFixtures.scripts(),
                    inlineStyleBridgeBytes: try RendererFixtures.inlineStyleBridge()
                )
            } catch {
                failure = String(describing: error)
            }
        }
    }
}

#Preview("Appearance editor") {
    AppearanceEditorPreview()
}
#endif
