import SwiftUI

@main
struct SmolApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    // AppDelegate opens every window itself; a WindowGroup would open its own window at launch.
    var body: some Scene {
        Settings { EmptyView() }
    }
}
