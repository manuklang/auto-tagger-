import AppKit
import SwiftUI

@main
struct TaggerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var settings = AppSettings()

    var body: some Scene {
        Window("Auto-Tagger", id: "main") {
            ContentView()
                .environment(settings)
                .environment(appDelegate.library)
                .frame(minWidth: 1000, minHeight: 600)
                .background(WindowCloseGuard { appDelegate.confirmDiscard() })
        }
        .defaultSize(width: 1240, height: 760)
        .commands {
            AppCommands(library: appDelegate.library)
        }

        Settings {
            SettingsView()
                .environment(settings)
        }
    }
}

/// A SwiftPM executable has no app bundle, so it starts as a background process without Dock icon or
/// menu bar unless it asks to be a regular app. It owns the library so quitting can ask about unsaved changes.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let library = LibraryModel()
    /// `library.revision` when the user last chose to discard. Closing the window quits the app, which
    /// would ask again; the answer only counts while nothing in the list has changed since.
    private var discardConfirmedAt: Int?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        confirmDiscard() ? .terminateNow : .terminateCancel
    }

    /// True if the app may close: nothing is being written, and nothing is pending or the user discards it.
    func confirmDiscard() -> Bool {
        if library.isSaving {
            NSSound.beep() // a save is writing files right now; let it finish
            return false
        }
        let count = library.pendingCount
        guard count > 0, discardConfirmedAt != library.revision else { return true }
        discardConfirmedAt = nil
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Ungespeicherte Änderungen"
        alert.informativeText = LibraryModel.unsavedMessage(files: count, losing: "Beim Beenden")
        alert.addButton(withTitle: "Abbrechen") // default (Return)
        let discard = alert.addButton(withTitle: "Verwerfen und beenden")
        discard.hasDestructiveAction = true
        let confirmed = alert.runModal() == .alertSecondButtonReturn
        if confirmed { discardConfirmedAt = library.revision }
        return confirmed
    }
}
