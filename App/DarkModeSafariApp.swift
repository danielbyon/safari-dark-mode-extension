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
        if let databaseURL = try? AppGroupPreferenceStore.databaseURL(groupIdentifier: groupIdentifier) {
            preferenceClient = PauseEverywhereClient(openStore: { try PreferenceStore.open(at: databaseURL) })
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
