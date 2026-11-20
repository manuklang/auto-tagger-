import Foundation
import Observation
import TaggerCore

/// User settings. Everything except secrets is stored as JSON in `UserDefaults`;
/// the Discogs token and Spotify keys live only in the Keychain.
@Observable @MainActor
final class AppSettings {
    static let defaultOrder = SettingsStore.defaultOrder
    static let defaultEnabled = SettingsStore.defaultEnabled
    static let defaultOptions = SettingsStore.defaultOptions

    private static let storageKey = "settings.v1"

    var options: TaggingOptions { didSet { save() } }
    var platformOrder: [PlatformID] { didSet { save() } }
    var enabled: Set<PlatformID> { didSet { save() } }
    var hasSeenBackupWarning: Bool { didSet { save() } }
    var credentials: Credentials { didSet { storeCredentials(oldValue) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let usesKeychain: Bool

    /// `usesKeychain: false` keeps credentials in memory only (for tests/previews).
    init(defaults: UserDefaults = .standard, usesKeychain: Bool = true) {
        self.defaults = defaults
        self.usesKeychain = usesKeychain
        let stored = SettingsStore.decode(defaults.data(forKey: Self.storageKey))
        options = stored.options
        platformOrder = stored.platformOrder
        enabled = stored.enabled
        hasSeenBackupWarning = stored.hasSeenBackupWarning
        credentials = usesKeychain
            ? Credentials(discogsToken: Keychain.get(account: "discogsToken"),
                          spotifyClientID: Keychain.get(account: "spotifyClientID"),
                          spotifySecret: Keychain.get(account: "spotifySecret"))
            : Credentials()
    }

    /// True if the platform needs keys that are not set.
    func isMissingCredentials(_ id: PlatformID) -> Bool {
        func present(_ s: String?) -> Bool { !(s ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        switch id {
        case .discogs: return !present(credentials.discogsToken)
        case .spotify: return !present(credentials.spotifyClientID) || !present(credentials.spotifySecret)
        default: return false
        }
    }

    /// Enabled platforms with usable credentials, in priority order.
    var activePlatforms: [PlatformID] {
        platformOrder.filter { enabled.contains($0) && !isMissingCredentials($0) }
    }

    /// Options for a run: `platforms` reflects the current order and enabled set.
    var runOptions: TaggingOptions {
        var o = options
        o.platforms = activePlatforms
        return o
    }

    private func save() {
        let stored = SettingsStore.Snapshot(options: options, platformOrder: platformOrder, enabled: enabled,
                                            hasSeenBackupWarning: hasSeenBackupWarning)
        if let data = SettingsStore.encode(stored) { defaults.set(data, forKey: Self.storageKey) }
    }

    private func storeCredentials(_ old: Credentials) {
        guard usesKeychain else { return }
        if credentials.discogsToken != old.discogsToken {
            Keychain.set(credentials.discogsToken, account: "discogsToken")
        }
        if credentials.spotifyClientID != old.spotifyClientID {
            Keychain.set(credentials.spotifyClientID, account: "spotifyClientID")
        }
        if credentials.spotifySecret != old.spotifySecret {
            Keychain.set(credentials.spotifySecret, account: "spotifySecret")
        }
    }
}
