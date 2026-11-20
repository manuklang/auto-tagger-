import Testing
import Foundation
@testable import TaggerCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/platforms/\(name)", withExtension: "json"))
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
