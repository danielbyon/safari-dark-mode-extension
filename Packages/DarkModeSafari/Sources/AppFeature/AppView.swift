import ComposableArchitecture
import SwiftUI

/// The root view owns a separate store for each application window.
public struct AppView: View {
    private let preferenceStorageAvailable: Bool

    @State
    private var store: StoreOf<AppFeature>

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    /// Creates a window with its application information collapsed.
    public init(preferenceClient: PauseEverywhereClient = .unavailable) {
        self.preferenceStorageAvailable = preferenceClient.isAvailable
        _store = State(initialValue: Store(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, preferenceClient)
        })
    }

    /// Shows the version supplied by the containing application.
    public var body: some View {
        VStack(alignment: .leading) {
            Text("Dark Mode for Safari")
                .font(.title)
                .accessibilityAddTraits(.isHeader)
            if !preferenceStorageAvailable {
                Text("Shared preferences are unavailable.")
                    .font(.footnote)
            } else if let isPaused = store.isPaused {
                Toggle("Pause Everywhere", isOn: Binding(
                    get: { isPaused },
                    set: { store.send(.pauseEverywhereChanged($0)) }
                ))
                .disabled(store.isPauseRequestInFlight)
                if let failure = store.pauseRequestFailure {
                    Text(failure.message)
                        .font(.footnote)
                }
            } else if let failure = store.pauseRequestFailure {
                Text(failure.message)
                    .font(.footnote)
            } else {
                ProgressView("Loading Pause Everywhere")
                    .font(.footnote)
            }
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
        .task {
            store.send(.task)
        }
    }
}
