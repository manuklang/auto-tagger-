import AppKit
import SwiftUI

/// Menu commands: ⌘S saves all, ⇧⌘S saves the selection, ⌘Z takes back the last save.
struct AppCommands: Commands {
    let library: LibraryModel

    var body: some Commands {
        CommandGroup(replacing: .saveItem) {
            Button("Speichern") { library.save(onlySelection: false) }
                .keyboardShortcut("s")
                .disabled(library.isBusy || library.pendingCount == 0)
            Button("Auswahl speichern") { library.save(onlySelection: true) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(library.isBusy || library.selectedPendingCount == 0)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Letztes Speichern rückgängig machen") { undo() }
                .keyboardShortcut("z")
                .disabled(library.isBusy || !library.canUndo)
        }
    }

    /// While a text field is being edited, ⌘Z undoes the typing there and never touches the files.
    private func undo() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable {
            editor.undoManager?.undo()
            return
        }
        library.undo()
    }
}
