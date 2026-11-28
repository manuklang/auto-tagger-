import SwiftUI
import TaggerCore

/// One proposed text field in the review pane: tick to include it in the save, the old value struck
/// through, and the new value as an editable text field.
struct FieldRow: View {
    let field: TagField
    let oldValue: String?
    let newValue: String?
    let isIncluded: Bool
    let setIncluded: @MainActor (Bool) -> Void
    let setText: @MainActor (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { isIncluded }, set: { setIncluded($0) })) {
                Text(field.germanName).font(.headline)
            }
            .toggleStyle(.checkbox)
            .help(isIncluded ? "Feld wird gespeichert" : "Feld wird nicht gespeichert")

            Group {
                if let oldValue, !oldValue.isEmpty {
                    Text(oldValue).strikethrough()
                } else {
                    Text("bisher leer").italic()
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .textSelection(.enabled)
            .accessibilityLabel("Alt: \(oldValue ?? "leer")")

            TextField("Neu", text: Binding(get: { newValue ?? "" }, set: { setText($0) }))
                .accessibilityLabel("Neu: \(field.germanName)")
            if isIncluded, (newValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Das Feld wird beim Speichern entfernt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
