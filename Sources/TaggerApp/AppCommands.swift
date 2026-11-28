import SwiftUI

/// Menu commands: ⌘S saves all, ⇧⌘S saves the selection, ⌥⌘Z takes back the last save. The standard
/// Undo/Redo (⌘Z/⇧⌘Z) stays for text editing.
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
        CommandGroup(after: .undoRedo) {
            Button("Letztes Speichern rückgängig machen") { library.undo() }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(library.isBusy || !library.canUndo)
        }
    }
}
