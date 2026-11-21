import SwiftUI
import TaggerCore

/// Field selection and matching options (inspector column).
struct OptionsInspector: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library

    private static let groups: [(String, [TagField])] = [
        ("Basis", [.title, .artist, .album, .albumArtist, .remixer, .trackNumber]),
        ("DJ", [.genre, .style, .bpm, .key]),
        ("Release", [.label, .releaseDate, .catalogNumber, .isrc, .publisher, .url]),
        ("Cover", [.cover]),
    ]

    var body: some View {
        @Bindable var settings = settings
        Form {
            ForEach(Self.groups, id: \.0) { title, fields in
                Section(title) {
                    ForEach(fields, id: \.self) { field in
                        Toggle(field.germanName, isOn: fieldBinding(field))
                    }
                }
            }
            Section("Optionen") {
                Toggle("Nur leere Felder füllen", isOn: $settings.options.onlyFillEmpty)
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Strenge", value: settings.options.threshold.formatted(.percent.precision(.fractionLength(0))))
                    Slider(value: $settings.options.threshold, in: 0.75...1.0, step: 0.01) {
                        Text("Strenge")
                    } minimumValueLabel: {
                        Text("locker")
                    } maximumValueLabel: {
                        Text("streng")
                    }
                    .labelsHidden()
                }
                Toggle("Längenabgleich", isOn: durationEnabled)
                if let tolerance = settings.options.durationTolerance {
                    Stepper(value: toleranceBinding, in: 5...30, step: 1) {
                        Text("Toleranz: \(Int(tolerance)) s")
                    }
                }
                Picker("Key-Format", selection: $settings.options.keyFormat) {
                    Text("Wie geliefert").tag(KeyFormat.original)
                    Text("Camelot (8A)").tag(KeyFormat.camelot)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(library.isRunning)
    }

    private func fieldBinding(_ field: TagField) -> Binding<Bool> {
        Binding {
            settings.options.fields.contains(field)
        } set: { on in
            if on { settings.options.fields.insert(field) } else { settings.options.fields.remove(field) }
        }
    }

    private var durationEnabled: Binding<Bool> {
        Binding {
            settings.options.durationTolerance != nil
        } set: { on in
            settings.options.durationTolerance = on ? 10 : nil
        }
    }

    private var toleranceBinding: Binding<Double> {
        Binding {
            settings.options.durationTolerance ?? 10
        } set: { settings.options.durationTolerance = $0 }
    }
}

extension TagField {
    var germanName: String {
        switch self {
        case .title: "Titel"
        case .artist: "Artist"
        case .album: "Album"
        case .albumArtist: "Album-Artist"
        case .remixer: "Remixer"
        case .label: "Label"
        case .genre: "Genre"
        case .style: "Style / Subgenre"
        case .bpm: "BPM"
        case .key: "Key"
        case .releaseDate: "Erscheinungsdatum"
        case .catalogNumber: "Katalognummer"
        case .isrc: "ISRC"
        case .trackNumber: "Tracknummer"
        case .publisher: "Verlag"
        case .url: "Link zur Quelle"
        case .cover: "Cover"
        }
    }
}
