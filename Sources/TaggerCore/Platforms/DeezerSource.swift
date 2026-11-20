import Foundation

public struct DeezerSource: PlatformSource {
    public let id = PlatformID.deezer
    private let http: HTTPClient

    public init(http: HTTPClient) { self.http = http }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        let title = PlatformSupport.searchTitle(q)
        func request(_ query: String) -> URLRequest {
            URLRequest(url: PlatformSupport.url("https://api.deezer.com/search", [("q", query), ("limit", "25")]))
        }
        var queries: [String] = []
        if let a = PlatformSupport.searchArtist(q) {
            queries.append("artist:\"\(a)\" track:\"\(title)\"")
            queries.append("\(a) \(title)")   // the fielded form returns nothing for some artists
        } else {
            queries.append("track:\"\(title)\"")
        }
        for query in queries {
            let found = try Self.parseSearch(try await http.data(request(query)))
            if !found.isEmpty { return found }
        }
        return []
    }

    public func complete(_ c: TrackCandidate) async throws -> TrackCandidate {
        let trackData = try await http.data(URLRequest(url: URL(string: "https://api.deezer.com/track/\(c.id)")!))
        var albumData: Data?
        if let albumID = try? Self.albumID(inTrack: trackData) {
            do { albumData = try await http.data(URLRequest(url: URL(string: "https://api.deezer.com/album/\(albumID)")!)) }
            catch is CancellationError { throw CancellationError() }
            catch { albumData = nil }   // album details are optional
        }
        return try Self.parseDetail(track: trackData, album: albumData, into: c)
    }

    // MARK: Parsing

    private struct SearchResponse: Decodable { let data: [Item] }
    private struct Item: Decodable {
        let id: Int
        let title: String
        let title_short: String?
        let title_version: String?
        let isrc: String?
        let link: String?
        let duration: Int?
        let artist: Artist?
        let album: Album?
    }
    private struct Artist: Decodable { let name: String }
    private struct Album: Decodable { let id: Int?; let title: String?; let cover_xl: String? }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let resp = try PlatformSupport.decode(SearchResponse.self, from: data)
        return resp.data.map { it in
            let plain = PlatformSupport.nonEmpty(it.title_short) ?? it.title
            let mix = PlatformSupport.nonEmpty(
                it.title_version?.trimmingCharacters(in: CharacterSet(charactersIn: "() []")))
            let artists = it.artist.map { [$0.name] } ?? []
            var tags = TrackTags()
            tags.title = it.title
            tags.artist = artists.first
            tags.album = PlatformSupport.nonEmpty(it.album?.title)
            tags.isrc = PlatformSupport.nonEmpty(it.isrc)
            tags.url = it.link
            return TrackCandidate(
                platform: .deezer, id: String(it.id), tags: tags, title: plain, mix: mix, artists: artists,
                duration: it.duration.map(TimeInterval.init),
                coverURL: it.album?.cover_xl.flatMap(URL.init(string:)),
                detailURL: it.link.flatMap(URL.init(string:)))
        }
    }

    private struct TrackDetail: Decodable {
        let bpm: Double?
        let isrc: String?
        let release_date: String?
        let track_position: Int?
        let album: Album?
    }
    private struct AlbumDetail: Decodable {
        let label: String?
        let release_date: String?
        let cover_xl: String?
        let genres: Genres?
        struct Genres: Decodable { let data: [Genre] }
        struct Genre: Decodable { let name: String }
    }

    static func albumID(inTrack data: Data) throws -> Int? {
        try PlatformSupport.decode(TrackDetail.self, from: data).album?.id
    }

    public static func parseDetail(track: Data, album: Data?, into base: TrackCandidate) throws -> TrackCandidate {
        let t = try PlatformSupport.decode(TrackDetail.self, from: track)
        var c = base
        if let bpm = t.bpm, bpm > 0 { c.tags.bpm = String(Int(bpm.rounded())) }   // Deezer reports 0 for "unknown"
        if let isrc = PlatformSupport.nonEmpty(t.isrc) { c.tags.isrc = isrc }
        if let d = PlatformSupport.date(t.release_date) { c.tags.releaseDate = d }
        if let n = t.track_position, n > 0 { c.tags.trackNumber = String(n) }
        if let album {
            let a = try PlatformSupport.decode(AlbumDetail.self, from: album)
            if let l = PlatformSupport.nonEmpty(a.label) { c.tags.label = l }
            if let g = PlatformSupport.nonEmpty(a.genres?.data.map(\.name).joined(separator: ", ")) { c.tags.genre = g }
            if c.tags.releaseDate == nil, let d = PlatformSupport.date(a.release_date) { c.tags.releaseDate = d }
            if let cover = a.cover_xl.flatMap(URL.init(string:)) { c.coverURL = cover }
        }
        return c
    }
}
