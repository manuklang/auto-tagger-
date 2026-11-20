import SwiftUI
import TaggerCore

/// Platform list: enable with the checkbox, drag to change the priority. The sidebar gets its glass from
/// the system, so there is no custom background here.
struct PlatformSidebar: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var settings = settings
        List {
            Section("Plattformen") {
                ForEach(settings.platformOrder, id: \.self) { id in
                    PlatformRow(id: id, error: library.platformErrors[id])
                }
                .onMove { from, to in settings.platformOrder.move(fromOffsets: from, toOffset: to) }
            }
        }
        .disabled(library.isRunning)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Text("Reihenfolge = Priorität. Die erste Plattform mit einem sicheren Treffer gewinnt.")
                .font(.caption)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PlatformRow: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings
    let id: PlatformID
    let error: String?

    var body: some View {
        HStack(spacing: 8) {
            Toggle(id.displayName, isOn: isEnabled)
                .toggleStyle(.checkbox)
            Spacer(minLength: 4)
            if settings.isMissingCredentials(id) {
                Button {
                    openSettings()
                } label: {
                    Label("Schlüssel fehlt", systemImage: "key.fill")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Zugangsdaten in den Einstellungen eintragen")
            }
            if let error {
                if error.contains("blocked") {
                    Text("blockiert")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.orange.opacity(0.3), in: .capsule)
                        .help("Die Seite blockiert automatische Abfragen (Cloudflare). Wird übersprungen.")
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(error)
                        .accessibilityLabel("Fehler: \(error)")
                }
            }
        }
    }

    private var isEnabled: Binding<Bool> {
        Binding {
            settings.enabled.contains(id)
        } set: { on in
            if on { settings.enabled.insert(id) } else { settings.enabled.remove(id) }
        }
    }
}
