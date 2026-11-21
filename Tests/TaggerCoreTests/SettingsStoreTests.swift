import Foundation
import Testing
@testable import TaggerCore

@Suite struct SettingsStoreTests {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func nilAndCorruptJSONGiveDefaults() {
        for input in [nil, data("not json"), data("[1,2,3]"), data("")] as [Data?] {
            let s = SettingsStore.decode(input)
            #expect(s.platformOrder == SettingsStore.defaultOrder)
            #expect(s.enabled == SettingsStore.defaultEnabled)
            #expect(s.hasSeenBackupWarning == false)
            #expect(s.options.fields == Set(TagField.allCases))
            #expect(s.options.threshold == 0.85)
        }
    }

    @Test func thresholdAndConcurrencyAreClamped() {
        let low = SettingsStore.decode(data(#"{"options": {"threshold": 0.1, "concurrency": 100}}"#))
        #expect(low.options.threshold == 0.75)
        #expect(low.options.concurrency == 8)
        let high = SettingsStore.decode(data(#"{"options": {"threshold": 7, "concurrency": 0}}"#))
        #expect(high.options.threshold == 1.0)
        #expect(high.options.concurrency == 1)
        let neg = SettingsStore.decode(data(#"{"options": {"threshold": -1, "concurrency": -3}}"#))
        #expect(neg.options.threshold == 0.75)
        #expect(neg.options.concurrency == 1)
    }

    @Test func missingFieldKeepsOthers() {
        let s = SettingsStore.decode(data(#"{"hasSeenBackupWarning": true, "options": {"threshold": 0.8, "onlyFillEmpty": true}}"#))
        #expect(s.hasSeenBackupWarning == true)
        #expect(s.options.threshold == 0.8)
        #expect(s.options.onlyFillEmpty == true)
        // Missing option fields and missing top-level fields fall back individually.
        #expect(s.options.keyFormat == .original)
        #expect(s.options.concurrency == 4)
        #expect(s.options.fields == Set(TagField.allCases))
        #expect(s.platformOrder == SettingsStore.defaultOrder)
        #expect(s.enabled == SettingsStore.defaultEnabled)
    }

    @Test func wrongTypedFieldFallsBackOnlyForThatField() {
        let s = SettingsStore.decode(data(#"{"hasSeenBackupWarning": "yes", "options": {"threshold": 0.9, "keyFormat": "bogus"}}"#))
        #expect(s.hasSeenBackupWarning == false)
        #expect(s.options.threshold == 0.9)
        #expect(s.options.keyFormat == .original)
    }

    @Test func unknownAndDuplicateIDsAreCleanedAndMissingAppended() {
        let s = SettingsStore.decode(data(#"{"platformOrder": ["discogs", "nope", "beatport", "discogs", "spotify"], "enabled": ["discogs", "nope"]}"#))
        #expect(Array(s.platformOrder.prefix(3)) == [.discogs, .beatport, .spotify])
        #expect(Set(s.platformOrder) == Set(PlatformID.allCases))
        #expect(s.platformOrder.count == PlatformID.allCases.count)
        // Appended platforms are enabled when they are enabled by default; beatsource stays off.
        #expect(s.enabled.contains(.discogs))
        #expect(s.enabled.contains(.juno))
        #expect(!s.enabled.contains(.beatsource))
    }

    @Test func userDisabledPlatformStaysDisabledWhenInOrder() {
        let order = SettingsStore.defaultOrder.map(\.rawValue).map { "\"\($0)\"" }.joined(separator: ",")
        let s = SettingsStore.decode(data(#"{"platformOrder": [\#(order)], "enabled": ["beatport"]}"#))
        #expect(s.enabled == [.beatport])
    }

    @Test func roundTrip() throws {
        var snap = SettingsStore.decode(nil)
        snap.hasSeenBackupWarning = true
        snap.platformOrder.swapAt(0, 1)
        snap.options.fields = [.title, .bpm]
        let decoded = SettingsStore.decode(SettingsStore.encode(snap))
        #expect(decoded.hasSeenBackupWarning)
        #expect(decoded.platformOrder == snap.platformOrder)
        #expect(decoded.options.fields == [.title, .bpm])
    }
}
