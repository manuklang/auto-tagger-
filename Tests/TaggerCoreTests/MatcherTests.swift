import Foundation
import Testing
@testable import TaggerCore

private func cand(_ title: String, mix: String? = nil, artists: [String] = ["Artist"],
                  duration: TimeInterval? = nil) -> TrackCandidate {
    TrackCandidate(platform: .beatport, id: UUID().uuidString, tags: TrackTags(), title: title,
                   mix: mix, artists: artists, duration: duration, coverURL: nil, detailURL: nil)
}

@Suite struct NormalizeTests {
    @Test func textBasics() {
        #expect(Normalize.text("Beyoncé – Halo (Original Mix)") == "beyonce halo")
        #expect(Normalize.text("Song feat. Someone") == "song")
        #expect(Normalize.text("Song ft. Someone (Dub Mix)") == "song dub mix")
        #expect(Normalize.text("Song (featuring Someone)") == "song")
        #expect(Normalize.text("Tom & Jerry") == "tom and jerry")
        #expect(Normalize.text("A — B") == "a b")
    }

    @Test func mixExtraction() {
        #expect(Normalize.mix("Track (Original Mix)") == "original mix")
        #expect(Normalize.mix("Track [Dub Mix]") == "dub mix")
        #expect(Normalize.mix("Track (Foo Remix) (Extended Mix)") == "extended mix")
        #expect(Normalize.mix("Track (Live)") == nil)
        #expect(Normalize.mix("Track") == nil)
    }

    @Test func splitArtists() {
        #expect(Normalize.splitArtists("A & B feat. C, D") == ["a", "b", "c", "d"])
    }
}

@Suite struct MatcherTests {
    let m = Matcher()

    @Test func originalMixWinsForPlainQuery() throws {
        let orig = cand("Track", mix: "Original Mix")
        let dub = cand("Track", mix: "Dub Mix")
        let q = TrackQuery(artist: "Artist", title: "Track", duration: nil)
        let best = try #require(m.best(q, in: [dub, orig]))
        #expect(best.id == orig.id)
        #expect(m.score(q, orig) >= 0.85)
    }

    @Test func titleWithMixInTitleField() throws {
        let orig = cand("Track (Original Mix)")
        let dub = cand("Track (Dub Mix)")
        let q = TrackQuery(artist: "Artist", title: "Track", duration: nil)
        #expect(m.best(q, in: [dub, orig])?.id == orig.id)
    }

    @Test func dubMixWinsForDubQuery() throws {
        let orig = cand("Track", mix: "Original Mix")
        let dub = cand("Track", mix: "Dub Mix")
        let q = TrackQuery(artist: "Artist", title: "Track (Dub Mix)", duration: nil)
        let best = try #require(m.best(q, in: [orig, dub]))
        #expect(best.id == dub.id)
        #expect(m.score(q, dub) >= 0.85)
    }

    @Test func featAccentAndAmpersandStillMatch() {
        let q = TrackQuery(artist: "Beyoncé & Jay", title: "Halo feat. X (Original Mix)", duration: nil)
        let c = cand("Halo", mix: "Original Mix", artists: ["Beyonce", "Jay"])
        #expect(m.best(q, in: [c]) != nil)
    }

    @Test func differentArtistRejected() {
        let q = TrackQuery(artist: "Artist", title: "Track", duration: nil)
        let c = cand("Track", mix: "Original Mix", artists: ["Completely Other Person"])
        #expect(m.best(q, in: [c]) == nil)
    }

    @Test func durationToleranceRejects() {
        var matcher = Matcher()
        matcher.durationTolerance = 10
        let q = TrackQuery(artist: "Artist", title: "Track", duration: 300)
        #expect(matcher.best(q, in: [cand("Track", duration: 330)]) == nil)
        #expect(matcher.best(q, in: [cand("Track", duration: 305)]) != nil)
    }

    @Test func scoreClamped() {
        let q = TrackQuery(artist: "Artist", title: "Track (Dub Mix)", duration: nil)
        let s = m.score(q, cand("Track", mix: "Dub Mix"))
        #expect(s >= 0 && s <= 1)
    }

    @Test func titleOnlyQuery() {
        let q = TrackQuery(artist: nil, title: "Track", duration: nil)
        #expect(m.best(q, in: [cand("Track", artists: ["Whoever"])]) != nil)
    }
}
