import SwiftUI
import TaggerCore

/// Settings window: API keys, stored only in the Keychain.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Form {
            Section {
                SecureField("Persönlicher Token", text: binding(\.discogsToken))
                Link("Token erstellen (Discogs → Einstellungen → Entwickler)",
                     destination: URL(string: "https://www.discogs.com/settings/developers")!)
            } header: {
                Text("Discogs")
            }
            Section {
                SecureField("Client-ID", text: binding(\.spotifyClientID))
                SecureField("Client-Secret", text: binding(\.spotifySecret))
                Link("App anlegen im Spotify Developer Dashboard",
                     destination: URL(string: "https://developer.spotify.com/dashboard")!)
            } header: {
                Text("Spotify")
            } footer: {
                Text("Die Schlüssel werden nur im macOS-Schlüsselbund gespeichert.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func binding(_ keyPath: WritableKeyPath<Credentials, String?>) -> Binding<String> {
        Binding {
            settings.credentials[keyPath: keyPath] ?? ""
        } set: { value in
            settings.credentials[keyPath: keyPath] = value.isEmpty ? nil : value
        }
    }
}
