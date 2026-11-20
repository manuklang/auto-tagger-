import SwiftUI

/// First-launch notice: the app writes into the files and makes no backups.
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
                Auto-Tagger schreibt direkt in deine Musikdateien und legt keine Sicherungskopien an. \
                Die ausgewählten Felder werden überschrieben. Sichere deine Bibliothek, zum Beispiel mit \
                Time Machine, bevor du viele Dateien taggst.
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
