import Foundation

public struct DiscogsSource: PlatformSource {
    public let id = PlatformID.discogs
    private let http: HTTPClient

    /// The token is sent as `Authorization: Discogs token=…` on every request.
    public init(token: String, limiter: RateLimiter) {
        self.http = HTTPClient(limiter: limiter, headers: ["Authorization": "Discogs token=\(token)"])
    }

    init(http: HTTPClient) { self.http = http }

    /// Searches releases, then expands the top 3 into one candidate per tracklist entry.
    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        var items: [(String, String)] = [("type", "release"), ("track", PlatformSupport.searchTitle(q)), ("per_page", "25")]
        if let a = PlatformSupport.searchArtist(q) { items.append(("artist", a)) }
        let url = PlatformSupport.url("https://api.discogs.com/database/search", items)
        let releases = try Self.parseSearch(try await http.data(URLRequest(url: url))).prefix(3)

        var out: [TrackCandidate] = []
        var lastError: Error?
        for r in releases {
            do {
                let data = try await http.data(URLRequest(url: URL(string: "https://api.discogs.com/releases/\(r.id)")!))
                out += try Self.candidates(fromRelease: data)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error   // one bad release must not hide the others
            }
        }
        if out.isEmpty, let lastError { throw lastError }
        return out
    }

    // MARK: Parsing

    private struct SearchResponse: Decodable { let results: [Item] }
    private struct Item: Decodable {
        let id: Int
        let title: String
        let year: String?
        let label: [String]?
        let catno: String?
        let genre: [String]?
        let style: [String]?
        let cover_image: String?
        let uri: String?
    }

    /// Discogs search returns *releases*; `title` is "Artist - Release title". Track-level data comes from `parseDetail`.
    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let resp = try PlatformSupport.decode(SearchResponse.self, from: data)
        return resp.results.map { it in
            var artist: String?, title = it.title
            if let r = it.title.range(of: " - ") {
                artist = PlatformSupport.discogsName(String(it.title[..<r.lowerBound]))
                title = String(it.title[r.upperBound...])
            }
            let artists = artist.flatMap { PlatformSupport.nonEmpty($0) }.map { [$0] } ?? []
            var tags = TrackTags()
            tags.title = title
            tags.artist = artists.first
            tags.label = it.label?.first.map(PlatformSupport.discogsName)
            tags.catalogNumber = PlatformSupport.nonEmpty(it.catno)
            tags.genre = PlatformSupport.nonEmpty(it.genre?.joined(separator: ", "))
            tags.style = PlatformSupport.nonEmpty(it.style?.joined(separator: ", "))
            tags.releaseDate = PlatformSupport.date(it.year)
            let page = it.uri.map { $0.hasPrefix("http") ? $0 : "https://www.discogs.com\($0)" }
            tags.url = page
            return TrackCandidate(
                platform: .discogs, id: String(it.id), tags: tags, title: title, mix: nil, artists: artists,
                duration: nil, coverURL: it.cover_image.flatMap { $0.isEmpty ? nil : URL(string: $0) },
                detailURL: page.flatMap(URL.init(string:)))
        }
    }

    private struct Release: Decodable {
        let id: Int?
        let released: String?
        let uri: String?
        let labels: [Label]?
        let genres: [String]?
        let styles: [String]?
        let tracklist: [Track]?
        let images: [Image]?
        let artists: [ArtistName]?
        struct Label: Decodable { let name: String; let catno: String? }
        struct Track: Decodable { let type_: String?; let position: String?; let title: String; let duration: String?; let artists: [ArtistName]? }
        struct Image: Decodable { let type: String?; let uri: String? }
        struct ArtistName: Decodable { let name: String }
    }

    public static func parseDetail(_ data: Data, into base: TrackCandidate) throws -> TrackCandidate {
        let r = try PlatformSupport.decode(Release.self, from: data)
        var c = base
        if let l = r.labels?.first {
            c.tags.label = PlatformSupport.nonEmpty(PlatformSupport.discogsName(l.name))
            if let n = PlatformSupport.nonEmpty(l.catno) { c.tags.catalogNumber = n }
        }
        if let g = PlatformSupport.nonEmpty(r.genres?.joined(separator: ", ")) { c.tags.genre = g }
        if let s = PlatformSupport.nonEmpty(r.styles?.joined(separator: ", ")) { c.tags.style = s }
        if let d = PlatformSupport.date(r.released) { c.tags.releaseDate = d }
        if let u = PlatformSupport.nonEmpty(r.uri) { c.tags.url = u }
        let image = r.images?.first { $0.type == "primary" } ?? r.images?.first
        if let uri = image?.uri, let url = URL(string: uri) { c.coverURL = url }
        let releaseArtists = (r.artists ?? []).map { PlatformSupport.discogsName($0.name) }
        if c.artists.isEmpty, !releaseArtists.isEmpty { c.artists = releaseArtists; c.tags.artist = releaseArtists.first }

        // Pick the tracklist entry that matches the candidate's track (by normalized base title).
        let tracks = (r.tracklist ?? []).filter { !$0.title.isEmpty }
        let wanted = Normalize.baseTitle(base.title)
        let wantedMix = Normalize.mix(base.title)
        let matches = tracks.filter { Normalize.baseTitle($0.title) == wanted }
        let track = matches.first { Normalize.mix($0.title) == wantedMix } ?? matches.first
        guard let track else { return c }

        c.title = track.title
        c.tags.title = track.title
        c.mix = nil
        if let pos = PlatformSupport.nonEmpty(track.position) { c.tags.trackNumber = pos }
        if let d = track.duration.flatMap(parseDuration) { c.duration = d }
        let trackArtists = (track.artists ?? []).map { PlatformSupport.discogsName($0.name) }.filter { !$0.isEmpty }
        if !trackArtists.isEmpty { c.artists = trackArtists; c.tags.artist = PlatformSupport.joinArtists(trackArtists) }
        else if !releaseArtists.isEmpty { c.tags.artist = PlatformSupport.joinArtists(releaseArtists) }
        return c
    }

    /// One candidate per real track of a `/releases/{id}` response, carrying the release-level metadata.
    public static func candidates(fromRelease data: Data) throws -> [TrackCandidate] {
        let r = try PlatformSupport.decode(Release.self, from: data)
        let releaseArtists = (r.artists ?? []).map { PlatformSupport.discogsName($0.name) }.filter { !$0.isEmpty }
        let image = r.images?.first { $0.type == "primary" } ?? r.images?.first
        let cover = image?.uri.flatMap(URL.init(string:))
        let page = PlatformSupport.nonEmpty(r.uri)
        let tracks = (r.tracklist ?? []).filter { ($0.type_ ?? "track") == "track" && !$0.title.isEmpty }

        return tracks.enumerated().map { i, t in
            let trackArtists = (t.artists ?? []).map { PlatformSupport.discogsName($0.name) }.filter { !$0.isEmpty }
            let artists = trackArtists.isEmpty ? releaseArtists : trackArtists
            var tags = TrackTags()
            tags.title = t.title
            tags.artist = PlatformSupport.joinArtists(artists)
            if let l = r.labels?.first {
                tags.label = PlatformSupport.nonEmpty(PlatformSupport.discogsName(l.name))
                tags.catalogNumber = PlatformSupport.nonEmpty(l.catno)
            }
            tags.genre = PlatformSupport.nonEmpty(r.genres?.joined(separator: ", "))
            tags.style = PlatformSupport.nonEmpty(r.styles?.joined(separator: ", "))
            tags.releaseDate = PlatformSupport.date(r.released)
            tags.trackNumber = PlatformSupport.nonEmpty(t.position)
            tags.url = page
            return TrackCandidate(
                platform: .discogs, id: "\(r.id.map(String.init) ?? "release")#\(i + 1)", tags: tags,
                title: t.title, mix: nil, artists: artists, duration: t.duration.flatMap(parseDuration),
                coverURL: cover, detailURL: page.flatMap(URL.init(string:)))
        }
    }

    /// "4:08" or "1:02:03" -> seconds.
    static func parseDuration(_ s: String) -> TimeInterval? {
        let parts = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty, !parts.contains(where: { $0 == nil }) else { return nil }
        let secs = parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        return secs > 0 ? TimeInterval(secs) : nil
    }
}
