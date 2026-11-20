import SwiftUI

/// Floating progress capsule above the table (functional layer: custom glass in a container).
struct ProgressBar: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                ProgressView(value: Double(library.counts.done), total: Double(max(library.runTotal, 1)))
                    .frame(width: 200)
                Text(summary)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
        }
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        let c = library.counts
        var parts = ["\(c.done) / \(library.runTotal)", "\(c.found) gefunden", "\(c.notFound) nicht gefunden"]
        if c.failed > 0 { parts.append("\(c.failed) Fehler") }
        if !library.isRunning && c.done < library.runTotal { parts.append("gestoppt") }
        return parts.joined(separator: " · ")
    }
}
