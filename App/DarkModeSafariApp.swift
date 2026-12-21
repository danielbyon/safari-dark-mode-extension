import AppFeature
import Foundation
import PreferencePersistence
import SwiftUI

@main
struct DarkModeSafariApp: App {
    @State
    private var pauseSession: PauseEverywhereSession

    init() {
        let groupIdentifier = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String ?? ""
        let preferenceClient: PauseEverywhereClient
        if let preferenceStore = try? AppGroupPreferenceStore.open(groupIdentifier: groupIdentifier) {
            preferenceClient = PauseEverywhereClient(store: preferenceStore)
        } else {
            preferenceClient = .unavailable
        }
        _pauseSession = State(initialValue: PauseEverywhereSession(preferenceClient: preferenceClient))
    }

    var body: some Scene {
        WindowGroup {
            AppView(pauseSession: pauseSession)
        }
    }
}
