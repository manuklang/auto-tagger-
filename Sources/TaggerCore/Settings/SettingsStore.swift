import Foundation

/// Pure encode/decode of the persisted (non-secret) settings. Decoding is lenient: every property
/// falls back to its default on its own, so a corrupt or older/newer file never loses unrelated settings.
public enum SettingsStore {
    public static let defaultOrder: [PlatformID] = [
        .beatport, .traxsource, .beatsource, .juno, .discogs, .bandcamp, .spotify, .deezer, .itunes, .musicbrainz,
    ]
    /// Beatsource is off by default: its catalogue now lives on Beatport.
    public static let defaultEnabled: Set<PlatformID> = Set(PlatformID.allCases).subtracting([.beatsource])
    public static let defaultOptions = TaggingOptions(platforms: defaultOrder.filter { defaultEnabled.contains($0) },
                                                      fields: Set(TagField.allCases))

    public struct Snapshot: Sendable {
        public var options: TaggingOptions
        public var platformOrder: [PlatformID]
        public var enabled: Set<PlatformID>
        public var hasSeenBackupWarning: Bool

        public init(options: TaggingOptions = SettingsStore.defaultOptions,
                    platformOrder: [PlatformID] = SettingsStore.defaultOrder,
                    enabled: Set<PlatformID> = SettingsStore.defaultEnabled,
                    hasSeenBackupWarning: Bool = false) {
            self.options = options; self.platformOrder = platformOrder
            self.enabled = enabled; self.hasSeenBackupWarning = hasSeenBackupWarning
        }
    }

    private struct Wire: Codable {
        var options: TaggingOptions
        var platformOrder: [PlatformID]
        var enabled: [PlatformID]
        var hasSeenBackupWarning: Bool
    }

    public static func encode(_ snapshot: Snapshot) -> Data? {
        let wire = Wire(options: snapshot.options, platformOrder: snapshot.platformOrder,
                        enabled: PlatformID.allCases.filter { snapshot.enabled.contains($0) },
                        hasSeenBackupWarning: snapshot.hasSeenBackupWarning)
        return try? JSONEncoder().encode(wire)
    }

    public static func decode(_ data: Data?) -> Snapshot {
        guard let data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return Snapshot()
        }
        var snapshot = Snapshot()
        if let o = root["options"] as? [String: Any] { snapshot.options = decodeOptions(o) }
        if let b = root["hasSeenBackupWarning"] as? Bool { snapshot.hasSeenBackupWarning = b }

        let storedOrder = platformIDs(root["platformOrder"])
        let storedEnabled = platformIDs(root["enabled"]).map(Set.init)
        if let storedOrder {
            var seen = Set<PlatformID>()
            let order = storedOrder.filter { seen.insert($0).inserted }
            let missing = defaultOrder.filter { !seen.contains($0) }
            snapshot.platformOrder = order + missing
            // A platform unknown to the stored order is new in this version: enable it if it is on by default.
            snapshot.enabled = (storedEnabled ?? defaultEnabled).union(missing.filter { defaultEnabled.contains($0) })
        } else if let storedEnabled {
            snapshot.enabled = storedEnabled
        }
        return snapshot
    }

    // MARK: - Helpers

    /// Known platform ids from a JSON array; unknown or non-string entries are dropped. nil if not an array.
    private static func platformIDs(_ value: Any?) -> [PlatformID]? {
        guard let array = value as? [Any] else { return nil }
        return array.compactMap { ($0 as? String).flatMap(PlatformID.init(rawValue:)) }
    }

    private static func decodeOptions(_ o: [String: Any]) -> TaggingOptions {
        var options = defaultOptions
        if let platforms = platformIDs(o["platforms"]) { options.platforms = platforms }
        if let fields = o["fields"] as? [Any] {
            options.fields = Set(fields.compactMap { ($0 as? String).flatMap(TagField.init(rawValue:)) })
        }
        if let b = o["onlyFillEmpty"] as? Bool { options.onlyFillEmpty = b }
        if let t = o["threshold"] as? Double, t.isFinite { options.threshold = min(1.0, max(0.75, t)) }
        if let d = o["durationTolerance"] as? Double { options.durationTolerance = d }
        if let k = (o["keyFormat"] as? String).flatMap(KeyFormat.init(rawValue:)) { options.keyFormat = k }
        if let c = o["concurrency"] as? Int { options.concurrency = min(8, max(1, c)) }
        return options
    }
}
