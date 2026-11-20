import SwiftUI
import TaggerCore
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @ViewState private var showsInspector = true
    @ViewState private var showsImporter = false
    @ViewState private var showsBackupWarning = false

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
            if case let .success(urls) = result { library.add(urls) }
        }
        .sheet(isPresented: $showsBackupWarning) {
            BackupWarning()
        }
        .onAppear {
            if !settings.hasSeenBackupWarning { showsBackupWarning = true }
        }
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

    @ViewBuilder
    private var primaryButton: some View {
        if library.isRunning {
            Button("Stopp", systemImage: "stop.fill") { library.stop() }
                .buttonStyle(.glassProminent)
                .help("Lauf anhalten; laufende Dateien bleiben unverändert")
        } else {
            Button("Taggen", systemImage: "play.fill") { library.start(settings: settings) }
                .buttonStyle(.glassProminent)
                .disabled(library.rows.isEmpty || settings.activePlatforms.isEmpty)
                .help(settings.activePlatforms.isEmpty ? "Keine Plattform aktiv" : "Alle Dateien taggen")
        }
    }
}
