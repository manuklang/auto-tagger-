import AppKit
import SwiftUI

@main
struct TaggerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var settings = AppSettings()
    @ViewState private var library = LibraryModel()

    var body: some Scene {
        Window("Auto-Tagger", id: "main") {
            ContentView()
                .environment(settings)
                .environment(library)
                .frame(minWidth: 1000, minHeight: 600)
        }
        .defaultSize(width: 1240, height: 760)

        Settings {
            SettingsView()
                .environment(settings)
        }
    }
}

/// A SwiftPM executable has no app bundle, so it starts as a background process without Dock icon or
/// menu bar unless it asks to be a regular app.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
