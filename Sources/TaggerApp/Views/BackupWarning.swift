import SwiftUI

/// First-launch notice: saving writes into the files and makes no backups.
struct BackupWarning: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("Vorher ein Backup machen")
                .font(.title2.bold())
            Text("""
                „Taggen“ sammelt nur Vorschläge. Erst „Speichern“ schreibt in deine Musikdateien, und \
                Auto-Tagger legt dabei keine Sicherungskopien an. „Rückgängig“ nimmt nur den letzten \
                Speichervorgang zurück, solange die App offen ist. Sichere deine Bibliothek, zum Beispiel \
                mit Time Machine, bevor du viele Dateien speicherst.
                """)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Verstanden") {
                settings.hasSeenBackupWarning = true
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 440)
        .interactiveDismissDisabled()
    }
}
