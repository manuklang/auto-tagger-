import SwiftUI
import TaggerCore

/// Window toolbar. Only one button is prominent at a time: Taggen/Stopp while nothing is pending
/// (or a run is going), otherwise Speichern.
struct MainToolbar: ToolbarContent {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @Binding var showsImporter: Bool
    @Binding var showsInspector: Bool
    @Binding var confirmsClear: Bool

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Dateien hinzufügen", systemImage: "plus") { showsImporter = true }
                .help("Dateien oder Ordner hinzufügen")
                .disabled(library.isBusy)
            Button("Liste leeren", systemImage: "trash") {
                if library.pendingCount > 0 { confirmsClear = true } else { library.clear() }
            }
            .help("Liste leeren (die Dateien bleiben unverändert)")
            .disabled(library.isBusy || library.rows.isEmpty)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            CoverMenu()
            undoButton
            saveButton
            runButton
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Inspektor", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                .help(showsInspector ? "Änderungen und Optionen ausblenden" : "Änderungen und Optionen einblenden")
        }
    }

    private var savesProminently: Bool { library.pendingCount > 0 && !library.isRunning }

    private var undoButton: some View {
        Button("Rückgängig", systemImage: "arrow.uturn.backward") { library.undo() }
            .disabled(!library.canUndo || library.isBusy)
            .help("Letztes Speichern rückgängig machen")
    }

    @ViewBuilder
    private var saveButton: some View {
        let count = library.pendingCount
        let button = Button(count > 0 ? "Speichern (\(count))" : "Speichern", systemImage: "square.and.arrow.down") {
            library.save(onlySelection: false)
        }
        .disabled(count == 0 || library.isBusy)
        .help(count == 0 ? "Keine offenen Änderungen" : "Alle offenen Änderungen in die Dateien schreiben")
        if savesProminently {
            button.buttonStyle(.glassProminent)
        } else {
            button
        }
    }

    @ViewBuilder
    private var runButton: some View {
        if library.isRunning {
            Button("Stopp", systemImage: "stop.fill") { library.stop() }
                .buttonStyle(.glassProminent)
                .help("Lauf anhalten; laufende Dateien bleiben unverändert")
        } else {
            let button = Button("Taggen", systemImage: "play.fill") { library.start(settings: settings) }
                .disabled(library.rows.isEmpty || library.isBusy || settings.activePlatforms.isEmpty
                          || settings.options.fields.isEmpty || library.tagTargets.isEmpty)
                .help(taggenHelp)
            if savesProminently {
                button
            } else {
                button.buttonStyle(.glassProminent)
            }
        }
    }

    private var taggenHelp: String {
        if library.isAdding { return "Dateien werden noch eingelesen" }
        if library.isSaving { return "Es wird gerade gespeichert" }
        if settings.activePlatforms.isEmpty { return "Keine Plattform aktiv" }
        if settings.options.fields.isEmpty { return "Kein Feld ausgewählt" }
        if !library.selection.isEmpty { return "Ausgewählte Dateien taggen (Vorschläge, noch nicht speichern)" }
        if library.tagTargets.isEmpty { return "Alle Dateien haben offene Änderungen" }
        return "Dateien ohne Vorschlag taggen (Vorschläge, noch nicht speichern)"
    }
}
