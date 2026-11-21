import Foundation
import Testing
@testable import TaggerCore

@Suite struct QueryBuilderTests {
    @Test func usesTagsWhenPresent() {
        let q = QueryBuilder.query(tags: TrackTags(title: "Halo", artist: "Beyoncé"),
                                   fileURL: URL(fileURLWithPath: "/x/ignored.mp3"), duration: 215)
        #expect(q.artist == "Beyoncé")
        #expect(q.title == "Halo")
        #expect(q.duration == 215)
    }

    @Test func parsesFilenameWhenNoTags() {
        let q = QueryBuilder.query(tags: TrackTags(),
                                   fileURL: URL(fileURLWithPath: "/x/01 - Artist - Title (Extended Mix).mp3"), duration: nil)
        #expect(q.artist == "Artist")
        #expect(q.title == "Title (Extended Mix)")
        #expect(q.duration == nil)
    }

    @Test func filenameWithoutSeparatorIsTitleOnly() {
        let q = QueryBuilder.query(tags: TrackTags(), fileURL: URL(fileURLWithPath: "/x/weird_name.flac"), duration: nil)
        #expect(q.artist == nil)
        #expect(q.title == "weird name")
    }

    @Test func emptyTagsAreTreatedAsMissing() {
        let q = QueryBuilder.query(tags: TrackTags(title: "  ", artist: ""),
                                   fileURL: URL(fileURLWithPath: "/x/A - B.wav"), duration: nil)
        #expect(q.artist == "A")
        #expect(q.title == "B")
    }

    @Test func degenerateFilenamesDoNotCrash() {
        for name in ["", ".mp3", " - .mp3", "01 - .mp3", "-.mp3"] {
            let q = QueryBuilder.query(tags: TrackTags(), fileURL: URL(fileURLWithPath: "/x/\(name)"), duration: nil)
            _ = q.title
        }
    }

    @Test func underscoreSeparatedFilename() {
        let q = QueryBuilder.query(tags: TrackTags(), fileURL: URL(fileURLWithPath: "/x/Artist_-_Title.mp3"), duration: nil)
        #expect(q.artist == "Artist")
        #expect(q.title == "Title")
    }

    @Test func titleNeverEmpty() {
        for name in ["", ".mp3", " - .mp3", "01 - .mp3", "-.mp3", "01.mp3"] {
            let q = QueryBuilder.query(tags: TrackTags(), fileURL: URL(fileURLWithPath: "/x/\(name)"), duration: nil)
            #expect(!q.title.isEmpty, "name: \(name)")
        }
    }

    @Test func trackNumberStrippedBeforeUnderscores() {
        let a = QueryBuilder.query(tags: TrackTags(), fileURL: URL(fileURLWithPath: "/x/01_Artist_-_Title.mp3"), duration: nil)
        #expect(a.artist == "Artist")
        #expect(a.title == "Title")
        let b = QueryBuilder.query(tags: TrackTags(), fileURL: URL(fileURLWithPath: "/x/3_Title.mp3"), duration: nil)
        #expect(b.artist == nil)
        #expect(b.title == "Title")
    }

    @Test func emptyArtistTagFallsBackToFilenameArtist() {
        let q = QueryBuilder.query(tags: TrackTags(title: "Losing It", artist: ""),
                                   fileURL: URL(fileURLWithPath: "/x/Fisher - Losing It.mp3"), duration: nil)
        #expect(q.artist == "Fisher")
        #expect(q.title == "Losing It")
        let q2 = QueryBuilder.query(tags: TrackTags(title: "Losing It"),
                                    fileURL: URL(fileURLWithPath: "/x/Fisher - Losing It.mp3"), duration: nil)
        #expect(q2.artist == "Fisher")
    }

    @Test func titleTagWithNoArtistAnywhereStaysArtistless() {
        let q = QueryBuilder.query(tags: TrackTags(title: "Intro"),
                                   fileURL: URL(fileURLWithPath: "/x/track01.mp3"), duration: nil)
        #expect(q.artist == nil)
    }
}
