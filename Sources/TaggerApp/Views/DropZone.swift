import SwiftUI

/// Empty state of the file list (content layer, no glass).
struct DropZone: View {
    var isLoading: Bool
    var onAdd: () -> Void

    var body: some View {
        if isLoading {
            ProgressView("Dateien werden eingelesen …")
        } else {
            ContentUnavailableView {
                Label("Dateien oder Ordner hierher ziehen", systemImage: "square.and.arrow.down.on.square")
            } description: {
                Text("MP3, FLAC, AIFF, WAV, M4A und OGG. Ordner werden mit allen Unterordnern eingelesen.")
            } actions: {
                Button("Dateien hinzufügen …", action: onAdd)
            }
        }
    }
}
