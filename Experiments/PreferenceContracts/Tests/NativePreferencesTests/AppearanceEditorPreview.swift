#if os(macOS)
import SwiftUI
@testable import NativePreferences

@MainActor
private struct AppearanceEditorPreview: View {
    @State
    private var database: SampleDatabase?
    @State
    private var editor: PreferenceSampleView?
    @State
    private var failure: String?

    var body: some View {
        Group {
            if let editor {
                editor
            } else if let failure {
                ContentUnavailableView(
                    "Appearance preview unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text(failure)
                )
            } else {
                ProgressView("Opening appearance editor")
            }
        }
        .task {
            guard editor == nil, failure == nil else {
                return
            }

            do {
                let sampleDatabase = try SampleDatabase()
                self.database = sampleDatabase
                editor = try await PreferenceSampleView.open(
                    address: "https://example.com/docs",
                    database: sampleDatabase.url,
                    resolverBytes: ResolverFixtures.bundle(),
                    rendererScripts: RendererFixtures.scripts(),
                    inlineStyleBridgeBytes: RendererFixtures.inlineStyleBridge()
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
