import SwiftUI

@main
struct SmolApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate

    // AppDelegate opens every window itself; a WindowGroup would open its own window at launch.
    // The App needs one scene, and Smol has no settings, so the menu drops the Settings… item.
    var body: some Scene {
        Settings { EmptyView() }
            .commands { CommandGroup(replacing: .appSettings) {} }
    }
}
