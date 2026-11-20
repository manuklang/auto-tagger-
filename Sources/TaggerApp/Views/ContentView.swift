import SwiftUI
import TaggerCore
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @ViewState private var showsInspector = true
    @ViewState private var showsImporter = false
    @ViewState private var showsBackupWarning = false
    @ViewState private var importError: String?

    var body: some View {
        NavigationSplitView {
            PlatformSidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            detail
                .inspector(isPresented: $showsInspector) {
                    OptionsInspector()
                        .inspectorColumnWidth(min: 260, ideal: 290, max: 380)
                }
        }
        .navigationTitle("Auto-Tagger")
        .toolbar { toolbar }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.audio, .folder],
                      allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls): library.add(urls)
            case let .failure(error): importError = error.localizedDescription
            }
        }
        .alert("Dateien konnten nicht hinzugefügt werden", isPresented: importErrorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .sheet(isPresented: $showsBackupWarning) {
            BackupWarning()
        }
        .onAppear {
            if !settings.hasSeenBackupWarning { showsBackupWarning = true }
        }
    }

    private var importErrorShown: Binding<Bool> {
        Binding { importError != nil } set: { if !$0 { importError = nil } }
    }

    // MARK: - Detail

    private var detail: some View {
        Group {
            if library.rows.isEmpty {
                DropZone(isLoading: library.isAdding) { showsImporter = true }
            } else {
                FileTable()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            if library.showsProgress {
                ProgressBar()
                    .padding(.bottom, 14)
                    .transition(.blurReplace.combined(with: .scale(0.9)))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !library.isRunning else { return false }
            library.add(urls)
            return true
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Dateien hinzufügen", systemImage: "plus") { showsImporter = true }
                .help("Dateien oder Ordner hinzufügen")
                .disabled(library.isRunning)
            Button("Liste leeren", systemImage: "trash") { library.clear() }
                .help("Liste leeren (die Dateien bleiben unverändert)")
                .disabled(library.isRunning || library.rows.isEmpty)
        }
        ToolbarItem(placement: .primaryAction) {
            primaryButton
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Optionen", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                .help(showsInspector ? "Optionen ausblenden" : "Optionen einblenden")
        }
    }

    private var taggenHelp: String {
        if library.isAdding { return "Dateien werden noch hinzugefügt" }
        if settings.activePlatforms.isEmpty { return "Keine Plattform aktiv" }
        if settings.options.fields.isEmpty { return "Kein Feld ausgewählt" }
        return "Alle Dateien taggen"
    }

    @ViewBuilder
    private var primaryButton: some View {
        if library.isRunning {
            Button("Stopp", systemImage: "stop.fill") { library.stop() }
                .buttonStyle(.glassProminent)
                .help("Lauf anhalten; laufende Dateien bleiben unverändert")
        } else {
            Button("Taggen", systemImage: "play.fill") { library.start(settings: settings) }
                .buttonStyle(.glassProminent)
                .disabled(library.rows.isEmpty || library.isAdding || settings.activePlatforms.isEmpty
                          || settings.options.fields.isEmpty)
                .help(taggenHelp)
        }
    }
}
