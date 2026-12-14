import ComposableArchitecture
import SwiftUI

/// The root view owns a separate store for each application window.
public struct AppView: View {
    @State
    private var store = Store(initialState: AppFeature.State()) {
        AppFeature()
    }

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    /// Creates a window with its application information collapsed.
    public init() {}

    /// Shows the version supplied by the containing application.
    public var body: some View {
        VStack(alignment: .leading) {
            Text("Dark Mode for Safari")
                .font(.title)
                .accessibilityAddTraits(.isHeader)
            DisclosureGroup("Application information", isExpanded: Binding(
                get: { store.isAppInformationExpanded },
                set: { store.send(.appInformationExpansionChanged($0)) }
            )) {
                if let version {
                    Text("Version \(version)")
                }
            }
        }
        .padding()
    }
}
