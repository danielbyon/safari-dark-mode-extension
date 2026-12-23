import ComposableArchitecture
import SwiftUI

/// One app-owned Pause Everywhere session shared by the application's windows.
@preconcurrency
@MainActor
public final class PauseEverywhereSession {
    let preferenceStorageAvailable: Bool
    let store: StoreOf<AppFeature>

    /// Creates shared pause state and read/write coordination for the supplied client.
    public init(preferenceClient: PauseEverywhereClient) {
        preferenceStorageAvailable = preferenceClient.isAvailable
        store = Store(initialState: AppFeature.State()) {
            AppFeature().dependency(\.pauseEverywhereClient, preferenceClient)
        }
    }
}

/// Shows the shared pause control and keeps application information local to each window.
public struct AppView: View {
    private let pauseSession: PauseEverywhereSession

    @State
    private var isAppInformationExpanded = false

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private var store: StoreOf<AppFeature> {
        pauseSession.store
    }

    /// Creates a window backed by the app's shared pause session.
    public init(pauseSession: PauseEverywhereSession) {
        self.pauseSession = pauseSession
    }

    /// Shows the version supplied by the containing application.
    public var body: some View {
        VStack(alignment: .leading) {
            Text("Dark Mode for Safari")
                .font(.title)
                .accessibilityAddTraits(.isHeader)
            if !pauseSession.preferenceStorageAvailable {
                Text("Shared preferences are unavailable.")
                    .font(.footnote)
            } else {
                if let displayed = store.pauseSnapshot {
                    Toggle("Pause Everywhere", isOn: Binding(
                        get: { displayed.isPaused },
                        set: { store.send(.pauseEverywhereChanged($0, displayed: displayed)) }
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
                if store.canRetryPauseRead {
                    Button("Retry") {
                        store.send(.retryPauseReadButtonTapped)
                    }
                }
            }
            DisclosureGroup("Application information", isExpanded: $isAppInformationExpanded) {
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
