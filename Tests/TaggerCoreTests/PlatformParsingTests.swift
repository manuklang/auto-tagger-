import Testing
import Foundation
@testable import TaggerCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/platforms/\(name)", withExtension: "json"))
    return try Data(contentsOf: url)
}

private func htmlFixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/platforms/\(name)", withExtension: "html"))
    return try Data(contentsOf: url)
}

@Suite struct PlatformParsingTests {
    // MARK: MusicBrainz
    @Test func musicBrainzSearch() throws {
        let cands = try MusicBrainzSource.parseSearch(fixture("musicbrainz-search"))
        #expect(cands.count == 3)
        let c = cands[2]
        #expect(c.platform == .musicbrainz)
        #expect(c.title == "Losing It")
        #expect(c.artists == ["FISHER"])
        #expect(c.duration == 249.773)
        #expect(c.tags.isrc == "USUG12103378")
        #expect(c.tags.releaseDate == "2018-12-21")
        #expect(cands[0].duration == nil)
        #expect(cands[0].tags.isrc == nil)
        #expect(cands[1].tags.releaseDate == "2019-01")
        // Real fixture: two Official soundtrack albums and one Compilation (excluded); the dated album wins.
        #expect(c.tags.album == "He’s All That: Music From the Netflix Film")
        #expect(c.detailURL?.absoluteString == "https://musicbrainz.org/release/1eb288ff-9546-4577-9d0a-e9eb01c4d416")
        #expect(c.coverURL?.absoluteString == "https://coverartarchive.org/release/1eb288ff-9546-4577-9d0a-e9eb01c4d416/front-500")
    }

    private func mbRecording(releases: String) -> Data {
        Data(#"{"recordings":[{"id":"rec","title":"T","artist-credit":[{"name":"A"}],"releases":[\#(releases)]}]}"#.utf8)
    }
    private func mbRelease(_ id: String, status: String = "Official", type: String, secondary: [String] = [], date: String? = nil) -> String {
        let sec = secondary.map { "\"\($0)\"" }.joined(separator: ",")
        let d = date.map { ",\"date\":\"\($0)\"" } ?? ""
        return #"{"id":"\#(id)","title":"Title \#(id)","status":"\#(status)","release-group":{"primary-type":"\#(type)","secondary-types":[\#(sec)]}\#(d)}"#
    }

    @Test func musicBrainzPrefersOfficialSingleOverFirstListedCompilation() throws {
        let data = mbRecording(releases: [
            mbRelease("comp", type: "Album", secondary: ["Compilation"], date: "2018-01-01"),
            mbRelease("djmix", type: "Album", secondary: ["DJ-mix"], date: "2017-01-01"),
            mbRelease("bootleg", status: "Bootleg", type: "Single", date: "2015-01-01"),
            mbRelease("album", type: "Album", date: "2018-08-01"),
            mbRelease("ep", type: "EP", date: "2018-02-01"),
            mbRelease("single-late", type: "Single", date: "2018-09-01"),
            mbRelease("single-early", type: "Single", date: "2018-07-13"),
        ].joined(separator: ","))
        let c = try #require(MusicBrainzSource.parseSearch(data).first)
        #expect(c.tags.album == "Title single-early")
        #expect(c.coverURL?.absoluteString == "https://coverartarchive.org/release/single-early/front-500")
        #expect(c.detailURL?.absoluteString == "https://musicbrainz.org/release/single-early")
        #expect(MusicBrainzSource.releaseID(from: c.detailURL) == "single-early")
    }

    @Test func musicBrainzFallsBackEpThenAlbum() throws {
        let c1 = try #require(MusicBrainzSource.parseSearch(mbRecording(releases: [
            mbRelease("album", type: "Album", date: "2018-01-01"), mbRelease("ep", type: "EP", date: "2019-01-01"),
        ].joined(separator: ","))).first)
        #expect(MusicBrainzSource.releaseID(from: c1.detailURL) == "ep")
        let c2 = try #require(MusicBrainzSource.parseSearch(mbRecording(releases: [
            mbRelease("comp", type: "Album", secondary: ["Compilation"]),
        ].joined(separator: ","))).first)
        #expect(MusicBrainzSource.releaseID(from: c2.detailURL) == nil)
        #expect(c2.coverURL == nil)
    }

    @Test func musicBrainzMultiArtistCredit() throws {
        let json = #"{"recordings":[{"id":"x","title":"T","artist-credit":[{"name":"A","joinphrase":" & ","artist":{"name":"A"}},{"name":"B","joinphrase":"","artist":{"name":"B"}}]}]}"#
        let c = try #require(MusicBrainzSource.parseSearch(Data(json.utf8)).first)
        #expect(c.artists == ["A", "B"])
        #expect(c.tags.artist == "A & B")
        #expect(c.coverURL == nil)
    }

    @Test func musicBrainzRelease() throws {
        let base = try MusicBrainzSource.parseSearch(fixture("musicbrainz-search"))[2]
        let c = try MusicBrainzSource.parseRelease(fixture("musicbrainz-release"), into: base)
        #expect(c.tags.label == "Astralwerks")
        #expect(c.tags.catalogNumber == nil)   // catalog-number is null in the real response
        #expect(c.tags.isrc == "USUG12103378")
        #expect(c.tags.releaseDate == "2018-12-21")   // recording's first-release-date wins over the release date
    }

    @Test func musicBrainzReleaseGenreAndCatalogNumber() throws {
        let json = #"{"date":"2020","label-info":[{"catalog-number":"CAR001","label":{"name":"Cat"}}],"genres":[{"name":"house","count":1},{"name":"tech house","count":3}]}"#
        let base = TrackCandidate(platform: .musicbrainz, id: "x", tags: TrackTags(), title: "T", mix: nil,
                                  artists: [], duration: nil, coverURL: nil, detailURL: nil)
        let c = try MusicBrainzSource.parseRelease(Data(json.utf8), into: base)
        #expect(c.tags.catalogNumber == "CAR001")
        #expect(c.tags.genre == "tech house")
        #expect(c.tags.releaseDate == "2020")
    }

    // MARK: Deezer
    @Test func deezerSearch() throws {
        let cands = try DeezerSource.parseSearch(fixture("deezer-search"))
        let c = try #require(cands.first)
        #expect(c.platform == .deezer)
        #expect(c.title == "Losing It")
        #expect(c.artists == ["Fisher"])
        #expect(c.duration == 248)
        #expect(c.tags.isrc == "CA5KR1821202")
        #expect(c.coverURL != nil)
    }

    @Test func deezerDetail() throws {
        let base = try DeezerSource.parseSearch(fixture("deezer-search"))[0]
        let c = try DeezerSource.parseDetail(track: fixture("deezer-track"), album: fixture("deezer-album"), into: base)
        #expect(c.tags.bpm == "125")
        #expect(c.tags.releaseDate == "2018-07-13")
        #expect(c.tags.label == "Fisher - Follow the FISH, LLC")
        #expect(c.tags.genre == "Dance")
        #expect(c.tags.trackNumber == "1")
        #expect(c.coverURL?.absoluteString.contains("1000x1000") == true)
    }

    @Test func deezerZeroBpmIsNil() throws {
        let track = Data(#"{"id":1,"bpm":0,"isrc":"X","release_date":"2020-01-02"}"#.utf8)
        let base = try DeezerSource.parseSearch(fixture("deezer-search"))[0]
        let c = try DeezerSource.parseDetail(track: track, album: nil, into: base)
        #expect(c.tags.bpm == nil)
        #expect(c.tags.releaseDate == "2020-01-02")
    }

    // MARK: iTunes
    @Test func itunesSearch() throws {
        let cands = try ITunesSource.parseSearch(fixture("itunes-search"))
        let c = try #require(cands.first)
        #expect(c.platform == .itunes)
        #expect(c.title == "Losing It")
        #expect(c.artists == ["FISHER"])
        #expect(c.coverURL?.absoluteString.contains("1000x1000") == true)
        #expect(c.coverURL?.absoluteString.contains("100x100") == false)
        #expect(c.tags.releaseDate == "2018-07-13")
        #expect(c.tags.genre == "Dance")
        #expect(c.tags.album == "Losing It - Single")
        #expect(c.duration != nil)
    }

    // MARK: Discogs
    @Test func discogsSearch() throws {
        let cands = try DiscogsSource.parseSearch(fixture("discogs-search"))
        #expect(cands.count == 2)
        let c = cands[0]
        #expect(c.platform == .discogs)
        #expect(c.id == "12345678")
        #expect(c.title == "Losing It")
        #expect(c.artists == ["Fisher"])
        #expect(c.tags.label == "Catch & Release")
        #expect(c.tags.catalogNumber == "CAR001")
        #expect(c.tags.genre == "Electronic")
        #expect(c.tags.style == "Tech House")
        #expect(c.tags.releaseDate == "2018")
        #expect(c.coverURL?.absoluteString == "https://i.discogs.com/cover-12345678.jpeg")
        #expect(c.tags.url == "https://www.discogs.com/release/12345678-Fisher-Losing-It")
    }

    @Test func discogsDetailPicksMatchingTrack() throws {
        let base = try DiscogsSource.parseSearch(fixture("discogs-search"))[0]
        let c = try DiscogsSource.parseDetail(fixture("discogs-release"), into: base)
        #expect(c.tags.label == "Catch & Release")
        #expect(c.tags.catalogNumber == "CAR001")
        #expect(c.tags.genre == "Electronic")
        #expect(c.tags.style == "Tech House")
        #expect(c.tags.releaseDate == "2018-07-13")
        #expect(c.duration == 248)
        #expect(c.tags.trackNumber == "1")
        #expect(c.title == "Losing It")
        #expect(c.coverURL?.absoluteString == "https://i.discogs.com/primary-12345678.jpeg")
    }

    @Test func discogsDetailSelectsMixTrackAndItsArtists() throws {
        var base = try DiscogsSource.parseSearch(fixture("discogs-search"))[0]
        base.title = "Losing It (Dub Mix)"
        let c = try DiscogsSource.parseDetail(fixture("discogs-release"), into: base)
        #expect(c.duration == 302)
        #expect(c.tags.trackNumber == "2")
        #expect(c.artists == ["Fisher", "Some Remixer"])
    }

    @Test func discogsDetailWithoutMatchKeepsReleaseLevel() throws {
        var base = try DiscogsSource.parseSearch(fixture("discogs-search"))[0]
        base.title = "Totally Different"
        let c = try DiscogsSource.parseDetail(fixture("discogs-release"), into: base)
        #expect(c.duration == nil)
        #expect(c.tags.trackNumber == nil)
        #expect(c.tags.label == "Catch & Release")
    }

    @Test func discogsCandidatesFromReleaseAreTrackLevel() throws {
        let cands = try DiscogsSource.candidates(fromRelease: fixture("discogs-release"))
        #expect(cands.count == 2)
        #expect(cands[0].title == "Losing It")
        #expect(cands[0].duration == 248)
        #expect(cands[0].tags.trackNumber == "1")
        #expect(cands[0].artists == ["Fisher"])
        let dub = cands[1]
        #expect(dub.title == "Losing It (Dub Mix)")
        #expect(dub.tags.title == "Losing It (Dub Mix)")
        #expect(dub.duration == 302)
        #expect(dub.tags.trackNumber == "2")
        #expect(dub.artists == ["Fisher", "Some Remixer"])
        #expect(dub.id != cands[0].id)
        for c in cands {
            #expect(c.platform == .discogs)
            #expect(c.tags.label == "Catch & Release")
            #expect(c.tags.catalogNumber == "CAR001")
            #expect(c.tags.genre == "Electronic")
            #expect(c.tags.style == "Tech House")
            #expect(c.tags.releaseDate == "2018-07-13")
            #expect(c.coverURL?.absoluteString == "https://i.discogs.com/primary-12345678.jpeg")
        }
    }

    @Test func discogsCandidatesSkipHeadings() throws {
        let json = #"{"id":1,"artists":[{"name":"X"}],"tracklist":[{"position":"","type_":"heading","title":"Side A"},{"position":"A1","type_":"track","title":"One","duration":""}]}"#
        let cands = try DiscogsSource.candidates(fromRelease: Data(json.utf8))
        #expect(cands.map(\.title) == ["One"])
        #expect(cands[0].artists == ["X"])
        #expect(cands[0].duration == nil)
        #expect(cands[0].tags.trackNumber == nil)   // vinyl position "A1" is not a numeric track number
    }

    @Test func discogsVinylPositionsAreNotTrackNumbers() throws {
        let json = #"{"id":1,"artists":[{"name":"Fisher"}],"tracklist":[{"position":"A1","type_":"track","title":"Losing It","duration":"4:08"}]}"#
        var base = try DiscogsSource.parseSearch(fixture("discogs-search"))[0]
        base.title = "Losing It"
        let c = try DiscogsSource.parseDetail(Data(json.utf8), into: base)
        #expect(c.title == "Losing It")
        #expect(c.tags.trackNumber == nil)
        for (pos, expected) in [("3", "3"), ("3/12", "3/12"), ("1-2", nil), ("", nil), ("B", nil)] as [(String, String?)] {
            let j = #"{"id":1,"artists":[{"name":"Fisher"}],"tracklist":[{"position":"\#(pos)","type_":"track","title":"Losing It"}]}"#
            #expect(try DiscogsSource.parseDetail(Data(j.utf8), into: base).tags.trackNumber == expected, "pos \(pos)")
            #expect(try DiscogsSource.candidates(fromRelease: Data(j.utf8))[0].tags.trackNumber == expected, "pos \(pos)")
        }
    }

    // MARK: Deezer fallback

    private actor Counter {
        var urls: [String] = []
        func add(_ u: String) { urls.append(u) }
    }
    private func deezerSource(_ counter: Counter, first: Data, second: Data) -> DeezerSource {
        let client = HTTPClient(limiter: RateLimiter(minInterval: .zero), headers: [:], transport: { req in
            await counter.add(req.url!.absoluteString)
            let n = await counter.urls.count
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (n == 1 ? first : second, resp)
        }, sleeper: { _ in })
        return DeezerSource(http: client)
    }

    @Test func deezerFallsBackToFreeTextOnlyWhenFieldedIsEmpty() async throws {
        let full = try fixture("deezer-search")
        let empty = Data(#"{"data":[],"total":0}"#.utf8)
        let q = TrackQuery(artist: "Fisher", title: "Losing It", duration: nil)

        let c1 = Counter()
        let r1 = try await deezerSource(c1, first: empty, second: full).search(q)
        #expect(!r1.isEmpty)
        let u1 = await c1.urls
        #expect(u1.count == 2)
        #expect(u1[0].contains("artist%3A") && u1[1].contains("q=fisher%20losing%20it"))

        let c2 = Counter()
        let r2 = try await deezerSource(c2, first: full, second: empty).search(q)
        #expect(!r2.isEmpty)
        #expect(await c2.urls.count == 1)
    }

    // MARK: Spotify
    @Test func spotifySearch() throws {
        let cands = try SpotifySource.parseSearch(fixture("spotify-search"))
        let c = try #require(cands.first)
        #expect(c.platform == .spotify)
        #expect(c.id == "5dmaGQVrrBGjQBvIcvtAVK")
        #expect(c.title == "Losing It")
        #expect(c.artists == ["FISHER"])
        #expect(c.duration == 248.036)
        #expect(c.tags.isrc == "CA5KR1821202")
        #expect(c.tags.album == "Losing It")
        #expect(c.tags.releaseDate == "2018-07-13")
        #expect(c.tags.trackNumber == "1")
        #expect(c.coverURL?.absoluteString == "https://i.scdn.co/image/ab67616d0000b273aaaa")
        #expect(c.detailURL?.absoluteString == "https://open.spotify.com/track/5dmaGQVrrBGjQBvIcvtAVK")
    }

    @Test func spotifyTokenParsing() throws {
        let t = try SpotifySource.parseToken(Data(#"{"access_token":"abc","token_type":"Bearer","expires_in":3600}"#.utf8))
        #expect(t.token == "abc")
        #expect(t.expiresIn == 3600)
    }

    @Test func malformedInputThrowsUnexpectedFormat() {
        let junk = Data("<html>nope</html>".utf8)
        #expect(throws: PlatformError.self) { try MusicBrainzSource.parseSearch(junk) }
        #expect(throws: PlatformError.self) { try DeezerSource.parseSearch(junk) }
        #expect(throws: PlatformError.self) { try ITunesSource.parseSearch(junk) }
        #expect(throws: PlatformError.self) { try DiscogsSource.parseSearch(junk) }
        #expect(throws: PlatformError.self) { try SpotifySource.parseSearch(junk) }
    }

    @Test func registryBuildsAllFiveSources() {
        let creds = Credentials(discogsToken: "t", spotifyClientID: "i", spotifySecret: "s")
        for id in [PlatformID.musicbrainz, .deezer, .itunes, .discogs, .spotify] {
            #expect(PlatformRegistry.make(id, credentials: creds)?.id == id)
        }
        #expect(PlatformRegistry.make(.discogs, credentials: Credentials()) == nil)
        #expect(PlatformRegistry.make(.spotify, credentials: Credentials()) == nil)
    }
}

// MARK: - Web-scraped sources (Beatport, Beatsource, Traxsource, Juno, Bandcamp)

@Suite struct WebPlatformParsingTests {
    // MARK: Beatport / Beatsource
    @Test func beatportSearch() throws {
        // Real capture ("Fisher" / "Losing It"), trimmed to 5 tracks.
        let cands = try BeatportSource.parseSearch(htmlFixture("beatport-search"))
        #expect(cands.count == 5)
        let c = cands[0]
        #expect(c.platform == .beatport)
        #expect(c.id == "10766349")
        #expect(c.title == "Losing It")
        #expect(c.mix == "Extended")
        #expect(c.artists == ["FISHER"])   // "(OZ)" disambiguation stripped
        #expect(c.tags.artist == "FISHER")
        #expect(c.tags.bpm == "125")
        #expect(c.tags.key == "G maj")
        #expect(c.tags.genre == "Tech House")
        #expect(c.tags.label == "Catch & Release")
        #expect(c.tags.album == "Losing It")
        #expect(c.tags.releaseDate == "2018-07-13")
        #expect(c.tags.isrc == "CA5KR1821203")
        #expect(c.tags.catalogNumber == "CR001B")
        #expect(c.tags.trackNumber == "1")
        #expect(c.duration == 400.509)
        #expect(c.coverURL?.absoluteString == "https://geo-media.beatport.com/image_size/1400x1400/fe8d9b3c-e42b-4c1d-85c7-699c522c09e4.jpg")
        #expect(c.detailURL?.absoluteString == "https://www.beatport.com/track/losing-it/10766349")
        #expect(c.tags.url == c.detailURL?.absoluteString)
        #expect(c.tags.title == "Losing It (Extended Mix)")
        #expect(c.tags.remixer == nil)

        #expect(cands[1].artists == ["Aatig", "FISHER"])
        #expect(cands[1].tags.artist == "Aatig & FISHER")
        #expect(cands[1].mix == "Extended Mix")
        #expect(cands[1].tags.key == "Eb min")

        #expect(cands[2].mix == "Original Mix")
        #expect(cands[2].tags.title == "Stop It")   // Original Mix is not appended

        // Sub-genre object, and a title that itself contains "Artist - ".
        #expect(cands[3].tags.style == "Dance")
        #expect(cands[3].mix == "MFresh Remix")
        #expect(cands[3].artists == ["MFresh"])   // only a "Beatsource Remixer": fall back to all entries
        #expect(cands[3].tags.remixer == "MFresh")
        #expect(cands[3].tags.bpm == "132")

        // Duplicate artist entries collapse.
        // ...and a Remixer entry goes to the remixer tag, not the artist tag.
        #expect(cands[4].artists == ["Bob Marley & The Wailers", "FISHER"])
        #expect(cands[4].tags.artist == "Bob Marley & The Wailers & FISHER")
        #expect(cands[4].tags.remixer == "FISHER")
    }

    @Test func beatportMissingNextDataThrows() throws {
        #expect(throws: PlatformError.unexpectedFormat("__NEXT_DATA__")) {
            try BeatportSource.parseSearch(htmlFixture("beatport-no-next-data"))
        }
        #expect(throws: PlatformError.unexpectedFormat("__NEXT_DATA__")) {
            try BeatsourceSource.parseSearch(htmlFixture("beatport-no-next-data"))
        }
        #expect(throws: PlatformError.self) { try BeatportSource.parseSearch(Data()) }
    }

    @Test func cloudflareChallengeIsReportedAsBlocked() throws {
        let page = try htmlFixture("cloudflare-challenge")
        #expect(throws: PlatformError.unexpectedFormat("blocked")) { try BeatportSource.parseSearch(page) }
        #expect(throws: PlatformError.unexpectedFormat("blocked")) { try BeatsourceSource.parseSearch(page) }
        #expect(throws: PlatformError.unexpectedFormat("blocked")) { try TraxsourceSource.parseSearch(page) }
        #expect(throws: PlatformError.unexpectedFormat("blocked")) { try JunoSource.parseSearch(page) }
    }

    private func nextData(_ json: String) -> Data {
        Data(#"<html><body><script id="__NEXT_DATA__" type="application/json">\#(json)</script></body></html>"#.utf8)
    }

    @Test func beatportFindsTracksArrayOutsideTheDocumentedPath() throws {
        // v4-style field names (`name`, nested key/genre/release.image) under an unexpected location.
        let track = #"""
        {"id":42,"name":"Track","mix_name":"Extended Mix","artists":[{"id":1,"name":"A"}],"bpm":128.4,
         "key":{"name":"G Minor"},"genre":{"name":"House"},"sub_genre":null,"label":{"name":"L"},
         "release":{"name":"R","image":{"uri":"https://x/y.jpg","dynamic_uri":"https://x/{w}x{h}/y.jpg"}},
         "publish_date":"2024-01-02","length_ms":300000}
        """#
        let json = #"{"props":{"pageProps":{"somethingElse":{"hits":[\#(track)]},"other":[{"foo":1}]}}}"#
        let c = try #require(BeatportSource.parseSearch(nextData(json)).first)
        #expect(c.id == "42")
        #expect(c.title == "Track")
        #expect(c.mix == "Extended Mix")
        #expect(c.artists == ["A"])
        #expect(c.tags.bpm == "128")
        #expect(c.tags.key == "G min")
        #expect(c.tags.genre == "House")
        #expect(c.tags.label == "L")
        #expect(c.tags.album == "R")
        #expect(c.coverURL?.absoluteString == "https://x/1400x1400/y.jpg")
        #expect(c.duration == 300)
    }

    @Test func beatportEmptyResultIsNotAnError() throws {
        let json = #"{"props":{"pageProps":{"dehydratedState":{"queries":[{"state":{"data":{"data":[],"count":0}}}]}}}}"#
        #expect(try BeatportSource.parseSearch(nextData(json)).isEmpty)
    }

    @Test func http403BecomesBlocked() async {
        let http = HTTPClient(limiter: RateLimiter(minInterval: .zero), headers: [:],
                              transport: { req in (Data(), HTTPURLResponse(url: req.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!) },
                              sleeper: { _ in })
        await #expect(throws: PlatformError.unexpectedFormat("blocked")) {
            try await BeatportSource(http: http).search(TrackQuery(artist: "Fisher", title: "Losing It", duration: nil))
        }
        await #expect(throws: PlatformError.unexpectedFormat("blocked")) {
            try await TraxsourceSource(http: http).search(TrackQuery(artist: "Fisher", title: "Losing It", duration: nil))
        }
    }

    @Test func beatportPrefersSearchQueryOverOtherTrackLists() throws {
        func track(_ n: String) -> String { #"{"track_id":1,"track_name":"\#(n)","mix_name":"Original Mix","bpm":120,"artists":[]}"# }
        let json = #"{"props":{"pageProps":{"dehydratedState":{"queries":[{"queryKey":["recommended"],"state":{"data":{"data":[\#(track("Other"))]}}},{"queryKey":["search-tracks",{"q":"x"}],"state":{"data":{"data":[\#(track("Wanted"))]}}}]}}}}"#
        #expect(try BeatportSource.parseSearch(nextData(json)).first?.title == "Wanted")
    }

    @Test func beatportJSONWithoutTracksThrows() {
        #expect(throws: PlatformError.self) { try BeatportSource.parseSearch(nextData(#"{"props":{"pageProps":{}}}"#)) }
        #expect(throws: PlatformError.self) { try BeatportSource.parseSearch(nextData("not json")) }
    }

    @Test func beatsourceSearch() throws {
        let c = try #require(BeatsourceSource.parseSearch(htmlFixture("beatsource-search")).first)
        #expect(c.platform == .beatsource)
        #expect(c.title == "Losing It")
        #expect(c.mix == "Extended")
        #expect(c.tags.genre == "Tech House")
        #expect(c.tags.bpm == "125")
        #expect(c.detailURL?.absoluteString == "https://www.beatsource.com/track/losing-it/10766349")
    }

    @Test func keyNormalization() {
        let cases = [("A Minor", "A min"), ("Eb Major", "Eb maj"), ("F# Minor", "F# min"), ("C Major", "C maj"),
                     ("Am", "A min"), ("F#m", "F# min"), ("Bb", "Bb maj"), ("Amin", "A min"), ("F#maj", "F# maj"),
                     ("A min", "A min"), ("B", "B maj"), ("Db Minor", "Db min")]
        for (raw, expected) in cases { #expect(PlatformSupport.normalizeKey(raw) == expected, "\(raw)") }
        #expect(PlatformSupport.normalizeKey("") == nil)
        #expect(PlatformSupport.normalizeKey("???") == nil)
    }

    // MARK: Traxsource
    @Test func traxsourceSearch() throws {
        let cands = try TraxsourceSource.parseSearch(htmlFixture("traxsource-search"))
        #expect(cands.count == 2)
        let c = cands[0]
        #expect(c.platform == .traxsource)
        #expect(c.id == "10304211")
        #expect(c.title == "Losing It")
        #expect(c.mix == "Original Mix")
        #expect(c.artists == ["Fisher"])
        #expect(c.tags.bpm == "125")
        #expect(c.tags.key == "A min")
        #expect(c.tags.genre == "Tech House")
        #expect(c.tags.label == "Catch & Release")
        #expect(c.tags.releaseDate == "2018-12-21")
        #expect(c.duration == 373)
        #expect(c.detailURL?.absoluteString == "https://www.traxsource.com/title/1530934/losing-it")
        #expect(c.coverURL != nil)
        #expect(cands[1].artists == ["Fisher", "Other Guy"])
        #expect(cands[1].mix == "Extended Mix")
        #expect(cands[1].tags.key == "F# maj")
        #expect(cands[1].tags.bpm == "126")
    }

    @Test func traxsourceNoRowsIsEmptyButNonHTMLThrows() throws {
        #expect(try TraxsourceSource.parseSearch(Data("<html><body><p>No results</p></body></html>".utf8)).isEmpty)
        #expect(throws: PlatformError.self) { try TraxsourceSource.parseSearch(Data()) }
    }

    @Test func traxsourceDetail() throws {
        let base = try #require(TraxsourceSource.parseSearch(htmlFixture("traxsource-search")).first)
        let c = try TraxsourceSource.parseDetail(htmlFixture("traxsource-title"), into: base)
        #expect(c.tags.catalogNumber == "CAR001")
        #expect(c.coverURL?.absoluteString == "https://geo-media.traxsource.com/cdn-cgi/image/w=1000/ts/1530934/cover.jpg")
        #expect(c.tags.bpm == "125")   // untouched
    }

    // MARK: Juno
    @Test func junoSearch() throws {
        let cands = try JunoSource.parseSearch(htmlFixture("juno-search"))
        #expect(cands.count == 2)
        let c = cands[0]
        #expect(c.platform == .juno)
        #expect(c.id == "6071234-01")
        #expect(c.title == "Losing It")
        #expect(c.artists == ["Fisher"])
        #expect(c.tags.label == "Catch & Release")
        #expect(c.tags.catalogNumber == "CAR001")
        #expect(c.tags.releaseDate == "2018-12-21")
        #expect(c.tags.genre == "Tech House")
        #expect(c.tags.bpm == "125")
        #expect(c.coverURL?.absoluteString == "https://imagescdn.junodownload.com/full/CS6071234-01A.jpg")
        #expect(c.detailURL?.absoluteString == "https://www.junodownload.com/products/fisher-losing-it/6071234-01/")
        #expect(cands[1].artists == ["Fisher", "Someone"])
        #expect(cands[1].tags.bpm == nil)
        #expect(cands[1].tags.releaseDate == "2019-03-03")
    }

    // MARK: Bandcamp (real captures)
    @Test func bandcampSearch() throws {
        let cands = try BandcampSource.parseSearch(fixture("bandcamp-search"))
        #expect(cands.count == 3)
        let c = cands[0]
        #expect(c.platform == .bandcamp)
        #expect(c.id == "395931563")
        #expect(c.title == "Losing It")
        #expect(c.mix == "Aleo Baile Edit")
        #expect(c.artists == ["Fisher"])
        #expect(c.coverURL?.absoluteString == "https://f4.bcbits.com/img/0468380033_10.jpg")
        #expect(c.detailURL?.absoluteString == "https://aleoofc.bandcamp.com/track/fisher-losing-it-aleo-baile-edit")
        #expect(cands[2].tags.album == "Halloween Essentials")
        #expect(cands[2].mix == "Evil Edit")
        #expect(cands[2].title == "Losing It")
    }

    @Test func bandcampDetail() throws {
        let base = try #require(BandcampSource.parseSearch(fixture("bandcamp-search")).first)
        let c = try BandcampSource.parseDetail(htmlFixture("bandcamp-track"), into: base)
        #expect(c.tags.releaseDate == "2023-05-11")
        #expect(c.tags.genre == "World")
        #expect(c.duration == 123)
        #expect(c.coverURL?.absoluteString == "https://f4.bcbits.com/img/a0468380033_10.jpg")
        #expect(c.tags.bpm == nil)
        #expect(c.tags.key == nil)
        #expect(throws: PlatformError.self) { try BandcampSource.parseDetail(Data("<html></html>".utf8), into: base) }
    }

    @Test func bandcampMalformedThrows() {
        #expect(throws: PlatformError.self) { try BandcampSource.parseSearch(Data("<html>x</html>".utf8)) }
    }

    @Test func registryBuildsWebSources() {
        for id in [PlatformID.beatport, .beatsource, .traxsource, .juno, .bandcamp] {
            #expect(PlatformRegistry.make(id, credentials: Credentials())?.id == id)
        }
    }
}
