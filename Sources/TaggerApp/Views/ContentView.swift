import SwiftUI
import TaggerCore
import UniformTypeIdentifiers

struct ContentView: View {
    enum InspectorTab: Hashable { case changes, options }

    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @ViewState private var showsInspector = true
    @ViewState private var inspectorTab = InspectorTab.changes
    @ViewState private var showsImporter = false
    @ViewState private var showsBackupWarning = false
    @ViewState private var confirmsClear = false
    @ViewState private var importError: String?

    var body: some View {
        NavigationSplitView {
            PlatformSidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            detail
                .inspector(isPresented: $showsInspector) {
                    inspector
                        .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
                }
        }
        .navigationTitle("Auto-Tagger")
        .toolbar {
            MainToolbar(showsImporter: $showsImporter, showsInspector: $showsInspector,
                        confirmsClear: $confirmsClear)
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.audio, .folder],
                      allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls): library.add(urls)
            case let .failure(error): importError = error.localizedDescription
            }
        }
        .alert("Dateien konnten nicht hinzugefügt werden", isPresented: binding(for: $importError)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .alert("Bild kann nicht verwendet werden", isPresented: coverErrorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.coverError ?? "")
        }
        .alert("Ungespeicherte Änderungen", isPresented: $confirmsClear) {
            Button("Abbrechen", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("Verwerfen und leeren", role: .destructive) { library.clear() }
        } message: {
            Text(LibraryModel.unsavedMessage(files: library.pendingCount, losing: "Beim Leeren der Liste"))
        }
        .sheet(isPresented: $showsBackupWarning) {
            BackupWarning()
        }
        .onAppear {
            if !settings.hasSeenBackupWarning { showsBackupWarning = true }
        }
    }

    private func binding(for message: Binding<String?>) -> Binding<Bool> {
        Binding { message.wrappedValue != nil } set: { if !$0 { message.wrappedValue = nil } }
    }

    private var coverErrorShown: Binding<Bool> {
        Binding { library.coverError != nil } set: { if !$0 { library.coverError = nil } }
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
            guard !library.isBusy else { return false }
            library.add(urls)
            return true
        }
    }

    // MARK: - Inspector

    private var inspector: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $inspectorTab) {
                Text("Änderungen").tag(InspectorTab.changes)
                Text("Optionen").tag(InspectorTab.options)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            switch inspectorTab {
            case .changes: ChangesPane().frame(maxHeight: .infinity)
            case .options: OptionsInspector()
            }
        }
    }
}
