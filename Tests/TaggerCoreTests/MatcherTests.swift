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
        #expect(Normalize.mix("Track (Part 2)") == nil)
        #expect(Normalize.mix("Track (Live)") == "live")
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

    @Test func flipIsAnExplicitMix() {
        #expect(Normalize.mix("Losing It (ELEVATD Flip)") == "elevatd flip")
        #expect(Normalize.mix("Track (Foo RMX)") == "foo rmx")
        #expect(Normalize.mix("Track (Refix)") == "refix")
        #expect(Normalize.mix("Track (Mashup)") == "mashup")
        let q = TrackQuery(artist: "Fisher", title: "Losing It", duration: nil)
        #expect(m.best(q, in: [cand("Losing It", mix: "ELEVATD FLIP", artists: ["Fisher"])]) == nil)
        #expect(m.best(q, in: [cand("Losing It (ELEVATD Flip)", artists: ["Fisher"])]) == nil)
    }

    @Test func bareExtendedMixFieldEqualsExtendedMix() {
        let q = TrackQuery(artist: "Artist", title: "Track (Extended Mix)", duration: nil)
        let bare = cand("Track", mix: "Extended")
        let full = cand("Track", mix: "Extended Mix")
        #expect(m.score(q, bare) == m.score(q, full))
        #expect(m.score(q, bare) > m.score(q, cand("Track")) )
    }

    @Test func bareOriginalMixFieldIsNeutral() throws {
        let q = TrackQuery(artist: "Artist", title: "Track", duration: nil)
        let c = cand("Track", mix: "Original")
        #expect(m.score(q, c) == m.score(q, cand("Track", mix: "Original Mix")))
        #expect(m.best(q, in: [c])?.id == c.id)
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
        // Title-only needs exact base title AND known durations within 3 s (I1).
        let q = TrackQuery(artist: nil, title: "Track", duration: 300)
        #expect(m.best(q, in: [cand("Track", artists: ["Whoever"], duration: 301)]) != nil)
    }

    @Test func titleOnlyWithoutDurationsIsRejected() {
        let q = TrackQuery(artist: nil, title: "Intro", duration: nil)
        #expect(m.best(q, in: [cand("Intro", artists: ["Anyone"])]) == nil)
        let qd = TrackQuery(artist: nil, title: "Intro", duration: 120)
        #expect(m.best(qd, in: [cand("Intro", artists: ["Anyone"])]) == nil)          // candidate duration unknown
        let q2 = TrackQuery(artist: nil, title: "Intro", duration: nil)
        #expect(m.best(q2, in: [cand("Intro", artists: ["Anyone"], duration: 120)]) == nil)  // query duration unknown
    }

    @Test func titleOnlyDurationWindow() {
        let q = TrackQuery(artist: nil, title: "Intro", duration: 120)
        #expect(m.best(q, in: [cand("Intro", artists: ["Anyone"], duration: 121)]) != nil)
        #expect(m.best(q, in: [cand("Intro", artists: ["Anyone"], duration: 130)]) == nil)
    }

    @Test func titleOnlyRequiresExactTitle() {
        let q = TrackQuery(artist: nil, title: "Intro", duration: 120)
        #expect(m.best(q, in: [cand("Intros", artists: ["Anyone"], duration: 120)]) == nil)
    }

    @Test func zeroArtistSimilarityIsRejectedEvenWithLooseThreshold() {
        let loose = Matcher(threshold: 0.6)
        let q = TrackQuery(artist: "Artist", title: "Track", duration: nil)
        #expect(loose.best(q, in: [cand("Track", artists: ["Completely Other Person"])]) == nil)
    }

    @Test func wrongMixAloneIsRejected() {
        let q = TrackQuery(artist: "Artist", title: "Track", duration: nil)
        #expect(m.best(q, in: [cand("Track", mix: "Dub Mix")]) == nil)
        #expect(m.best(q, in: [cand("Track (Instrumental)")]) == nil)
    }

    @Test func differentRemixRejected() {
        let q = TrackQuery(artist: "Artist", title: "Track (Foo Remix)", duration: nil)
        #expect(m.best(q, in: [cand("Track", mix: "Bar Remix")]) == nil)
    }

    @Test func extendedIsAcceptableForPlainQuery() {
        let q = TrackQuery(artist: "Artist", title: "Track", duration: nil)
        #expect(m.best(q, in: [cand("Track", mix: "Extended Mix")]) != nil)
    }

    @Test func dashFormMixMatches() {
        let q = TrackQuery(artist: "Artist", title: "Track - Extended Mix", duration: nil)
        #expect(m.best(q, in: [cand("Track", mix: "Extended Mix")]) != nil)
        #expect(Normalize.mix("Track - Extended Mix") == "extended mix")
        #expect(Normalize.text("Song feat. X - Dub Mix") == "song dub mix")
    }

    @Test func tieBreakUsesUnclampedScore() throws {
        let q = TrackQuery(artist: "Artist", title: "Halo (Dub Mix)", duration: nil)
        let plain = cand("Halo", mix: "Extended Mix")
        let exact = cand("Halo", mix: "Dub Mix")
        #expect(m.best(q, in: [exact, plain])?.id == exact.id)
        let q2 = TrackQuery(artist: "Artist", title: "Halo", duration: nil)
        let two = cand("Halo 2"), one = cand("Halo")
        #expect(m.best(q2, in: [two, one])?.id == one.id)

        // Real clamped tie: "Tracks (Dub Mix)" raw ~1.03, exact raw 1.05; both clamp to 1.0.
        let q3 = TrackQuery(artist: "Artist", title: "Track (Dub Mix)", duration: nil)
        let near = cand("Tracks", mix: "Dub Mix"), exactDub = cand("Track", mix: "Dub Mix")
        #expect(m.score(q3, near) == 1 && m.score(q3, exactDub) == 1)
        #expect(m.best(q3, in: [near, exactDub])?.id == exactDub.id)
    }

    @Test func numberedTitlesDiffer() {
        let q = TrackQuery(artist: "Artist", title: "Part 1", duration: nil)
        #expect(m.best(q, in: [cand("Part 2")]) == nil)
        let q2 = TrackQuery(artist: "Artist", title: "Part II", duration: nil)
        #expect(m.best(q2, in: [cand("Part III")]) == nil)
    }

    @Test func similarArtistNamesRejected() {
        let q = TrackQuery(artist: "Mike Dean", title: "Track", duration: nil)
        #expect(m.best(q, in: [cand("Track", artists: ["Mike Dune"])]) == nil)
        let q2 = TrackQuery(artist: "Florence and the Machine", title: "Track", duration: nil)
        #expect(m.best(q2, in: [cand("Track", artists: ["Florence & The Machine"])]) != nil)
    }

    @Test func emptyQueryTitleNil() {
        let q = TrackQuery(artist: "Artist", title: " (Original Mix) ", duration: nil)
        #expect(m.best(q, in: [cand("Track")]) == nil)
    }

    @Test func candidateWithoutArtistsNeedsExactTitleAndDurations() {
        let q = TrackQuery(artist: "Artist", title: "Track", duration: 300)
        #expect(m.best(q, in: [cand("Track", artists: [], duration: 301)]) != nil)
        #expect(m.best(q, in: [cand("Track", artists: [], duration: 310)]) == nil)
        #expect(m.best(q, in: [cand("Track", artists: [])]) == nil)
        #expect(m.best(q, in: [cand("Tracks of", artists: [], duration: 300)]) == nil)
    }
}

@Suite struct MixedKeywordTests {
    @Test func mixedIsAnExplicitMix() {
        #expect(Normalize.mix("Losing It (Mixed)") == "mixed")
        let q = TrackQuery(artist: "Artist", title: "Losing It", duration: nil)
        let m = Matcher(threshold: 0.85)
        #expect(m.score(q, cand("Losing It (Mixed)")) < 0.85)
        #expect(m.score(q, cand("Losing It")) >= 0.85)
        #expect(m.best(q, in: [cand("Losing It (Mixed)")]) == nil)
    }
}
