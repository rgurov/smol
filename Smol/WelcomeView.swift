import SwiftUI

/// The one screen shown when Smol opens without files, for example from Launchpad.
struct WelcomeView: View {
    let chooseFiles: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 80, height: 80)
                    .accessibilityHidden(true)
                Text("Smol").font(.title2.weight(.semibold))
                Text("Makes videos and photos smaller, right from Finder.")
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)

            Form {
                Section("How to use") {
                    Step(number: 1, text: "Select videos or photos in Finder.")
                    Step(number: 2, text: "Control-click and choose Quick Actions → Compress with Smol.")
                    Step(number: 3, text: "Pick a preset and click Compress. The smaller copy appears next to the original.")
                }
                Section {
                    LabeledContent {
                        Button("Open System Settings", action: Self.openExtensionSettings)
                    } label: {
                        Text("Not in the menu?")
                        Text(Self.extensionPath)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Spacer()
                Button("Choose Files…", action: chooseFiles).keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private static var extensionPath: String {
        if #available(macOS 15, *) {
            "Turn on Smol in System Settings → General → Login Items & Extensions → Finder."
        } else {
            "Turn on Smol in System Settings → Privacy & Security → Extensions → Finder."
        }
    }

    private static func openExtensionSettings() {
        // Extensions moved from Privacy & Security to Login Items & Extensions in macOS 15.
        let pane = if #available(macOS 15, *) { "com.apple.LoginItems-Settings.extension" } else { "com.apple.ExtensionsPreferences" }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(pane)")!)
    }
}

private struct Step: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number).").foregroundStyle(.secondary).monospacedDigit().frame(width: 16, alignment: .trailing)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
