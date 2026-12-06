import AppKit

@main
enum StoreKitAccessTestHostApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = StoreKitAccessTestHostDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}

private final class StoreKitAccessTestHostDelegate: NSObject, NSApplicationDelegate {
    private var purchaseAnchorWindow: NSWindow?

    /// Provides the window StoreKit uses to present local purchases in hosted tests.
    func applicationDidFinishLaunching(_: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "StoreKit Access Test Host"
        window.center()
        window.makeKeyAndOrderFront(nil)
        purchaseAnchorWindow = window
        NSApp.activate(ignoringOtherApps: true)
    }
}
