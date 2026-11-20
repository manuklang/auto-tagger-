import SwiftUI
import TaggerCore

/// Settings window: API keys, stored only in the Keychain.
///
/// Edits stay in local drafts and are written (trimmed) on submit, when a field loses focus, and when the
/// window closes, so the Keychain is not hit on every keystroke.
struct SettingsView: View {
    private enum Field: Hashable { case discogsToken, spotifyClientID, spotifySecret }

    @Environment(AppSettings.self) private var settings
    @ViewState private var discogsToken = ""
    @ViewState private var spotifyClientID = ""
    @ViewState private var spotifySecret = ""
    @FocusState private var focus: Field?

    var body: some View {
        Form {
            Section {
                SecureField("Persönlicher Token", text: $discogsToken)
                    .focused($focus, equals: .discogsToken)
                Link("Token erstellen (Discogs → Einstellungen → Entwickler)",
                     destination: URL(string: "https://www.discogs.com/settings/developers")!)
            } header: {
                Text("Discogs")
            }
            Section {
                SecureField("Client-ID", text: $spotifyClientID)
                    .focused($focus, equals: .spotifyClientID)
                SecureField("Client-Secret", text: $spotifySecret)
                    .focused($focus, equals: .spotifySecret)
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
        .onSubmit(commit)
        .onChange(of: focus) { commit() }
        .onAppear(perform: load)
        .onDisappear(perform: commit)
    }

    private func load() {
        discogsToken = settings.credentials.discogsToken ?? ""
        spotifyClientID = settings.credentials.spotifyClientID ?? ""
        spotifySecret = settings.credentials.spotifySecret ?? ""
    }

    /// Trims whitespace and newlines and writes changed values (empty = delete) to the Keychain.
    private func commit() {
        func cleaned(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        let token = cleaned(discogsToken), id = cleaned(spotifyClientID), secret = cleaned(spotifySecret)
        if settings.credentials.discogsToken != token { settings.credentials.discogsToken = token }
        if settings.credentials.spotifyClientID != id { settings.credentials.spotifyClientID = id }
        if settings.credentials.spotifySecret != secret { settings.credentials.spotifySecret = secret }
        // Show the trimmed values back in the fields.
        discogsToken = token ?? ""; spotifyClientID = id ?? ""; spotifySecret = secret ?? ""
    }
}
