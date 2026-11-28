import SwiftUI

/// Floating progress capsule above the table (functional layer: custom glass in a container). Shows the
/// running (or last) tagging run, or the result of the last save/undo.
struct ProgressBar: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                if library.isSaving {
                    ProgressView().controlSize(.small)
                    Text("Wird geschrieben und geprüft …")
                        .font(.callout)
                } else if let summary = library.writeSummary {
                    Image(systemName: summary.verifyFailed + summary.failed == 0
                          ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(summary.verifyFailed + summary.failed == 0 ? .green : .red)
                        .accessibilityHidden(true)
                    Text(summary.text)
                        .font(.callout.monospacedDigit())
                } else {
                    ProgressView(value: Double(library.counts.done), total: Double(max(library.runTotal, 1)))
                        .frame(width: 200)
                    Text(runSummary)
                        .font(.callout.monospacedDigit())
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
        }
        .accessibilityElement(children: .combine)
    }

    private var runSummary: String {
        let c = library.counts
        var parts = ["\(c.done) / \(library.runTotal)"]
        switch library.runKind {
        case .tag:
            parts += ["\(c.found) gefunden", "\(c.notFound) nicht gefunden"]
        case .cover:
            parts += ["\(c.found) Cover gefunden", "\(c.notFound + c.failed) ohne Cover"]
        }
        if library.runKind == .tag, c.failed > 0 { parts.append("\(c.failed) Fehler") }
        if !library.isRunning && c.done < library.runTotal { parts.append("gestoppt") }
        return parts.joined(separator: " · ")
    }
}
