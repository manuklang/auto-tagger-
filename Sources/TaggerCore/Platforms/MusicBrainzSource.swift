import Foundation

public struct MusicBrainzSource: PlatformSource {
    public let id = PlatformID.musicbrainz
    private let http: HTTPClient

    public init(http: HTTPClient) { self.http = http }

    private static func lucene(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        var query = "recording:\"\(Self.lucene(PlatformSupport.searchTitle(q)))\""
        if let a = PlatformSupport.searchArtist(q) { query += " AND artist:\"\(Self.lucene(a))\"" }
        let url = PlatformSupport.url("https://musicbrainz.org/ws/2/recording",
                                      [("query", query), ("fmt", "json"), ("inc", "releases+isrcs"), ("limit", "25")])
        return try Self.parseSearch(try await http.data(URLRequest(url: url)))
    }

    public func complete(_ c: TrackCandidate) async throws -> TrackCandidate {
        guard let releaseID = Self.releaseID(from: c.detailURL) else { return c }
        let url = PlatformSupport.url("https://musicbrainz.org/ws/2/release/\(releaseID)",
                                      [("inc", "labels+genres"), ("fmt", "json")])
        return try Self.parseRelease(try await http.data(URLRequest(url: url)), into: c)
    }

    /// The chosen release id lives in `detailURL` (`https://musicbrainz.org/release/{id}`); recording-level
    /// candidates (no suitable release) carry `…/recording/{id}` and yield nil.
    static func releaseID(from detail: URL?) -> String? {
        guard let parts = detail?.pathComponents, let i = parts.firstIndex(of: "release"), i + 1 < parts.count else { return nil }
        return parts[i + 1]
    }

    // MARK: Parsing

    private struct SearchResponse: Decodable { let recordings: [Recording] }
    private struct Recording: Decodable {
        let id: String
        let title: String
        let length: Int?
        let artistCredit: [Credit]?
        let firstReleaseDate: String?
        let isrcs: [String]?
        let releases: [Release]?

        enum CodingKeys: String, CodingKey {
            case id, title, length, isrcs, releases
            case artistCredit = "artist-credit"
            case firstReleaseDate = "first-release-date"
        }
    }
    private struct Credit: Decodable {
        let name: String?
        let artist: Named?
    }
    private struct Named: Decodable { let name: String }
    private struct Release: Decodable {
        let id: String
        let title: String?
        let date: String?
        let status: String?
        let releaseGroup: Group?
        struct Group: Decodable {
            let primaryType: String?
            let secondaryTypes: [String]?
            enum CodingKeys: String, CodingKey { case primaryType = "primary-type", secondaryTypes = "secondary-types" }
        }
        enum CodingKeys: String, CodingKey { case id, title, date, status; case releaseGroup = "release-group" }
    }

    /// Official first, then Single > EP > Album > other, earliest date wins ties.
    /// Compilations and DJ-mixes are never chosen (their label/catalog/cover belong to someone else's product).
    private static func chooseRelease(_ releases: [Release]?) -> Release? {
        let excluded: Set<String> = ["compilation", "dj-mix"]
        func rank(_ r: Release) -> (Int, Int, String) {
            let type: Int
            switch r.releaseGroup?.primaryType?.lowercased() {
            case "single": type = 0
            case "ep": type = 1
            case "album": type = 2
            default: type = 3
            }
            return (r.status == "Official" ? 0 : 1, type, PlatformSupport.date(r.date) ?? "9999")
        }
        return (releases ?? [])
            .filter { r in !(r.releaseGroup?.secondaryTypes ?? []).contains { excluded.contains($0.lowercased()) } }
            .min { a, b in
                let (x, y) = (rank(a), rank(b))
                return (x.0, x.1, x.2) < (y.0, y.1, y.2)
            }
    }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let resp = try PlatformSupport.decode(SearchResponse.self, from: data)
        return resp.recordings.map { r in
            let artists = (r.artistCredit ?? []).compactMap { PlatformSupport.nonEmpty($0.name ?? $0.artist?.name) }
            let release = chooseRelease(r.releases)
            var tags = TrackTags()
            tags.title = r.title
            tags.artist = PlatformSupport.joinArtists(artists)
            tags.isrc = r.isrcs?.first
            tags.album = PlatformSupport.nonEmpty(release?.title)
            tags.releaseDate = PlatformSupport.date(r.firstReleaseDate) ?? PlatformSupport.date(release?.date)
            let detail = release.flatMap { URL(string: "https://musicbrainz.org/release/\($0.id)") }
                ?? URL(string: "https://musicbrainz.org/recording/\(r.id)")
            tags.url = detail?.absoluteString
            return TrackCandidate(
                platform: .musicbrainz, id: r.id, tags: tags, title: r.title, mix: nil, artists: artists,
                duration: r.length.map { TimeInterval($0) / 1000 },
                coverURL: release.flatMap { URL(string: "https://coverartarchive.org/release/\($0.id)/front-500") },
                detailURL: detail)
        }
    }

    private struct ReleaseDetail: Decodable {
        let date: String?
        let labelInfo: [LabelInfo]?
        let genres: [Genre]?
        struct LabelInfo: Decodable {
            let catalogNumber: String?
            let label: Named?
            enum CodingKeys: String, CodingKey { case catalogNumber = "catalog-number", label }
        }
        struct Genre: Decodable { let name: String; let count: Int? }
        enum CodingKeys: String, CodingKey { case date, genres; case labelInfo = "label-info" }
    }

    public static func parseRelease(_ data: Data, into base: TrackCandidate) throws -> TrackCandidate {
        let r = try PlatformSupport.decode(ReleaseDetail.self, from: data)
        var c = base
        let info = r.labelInfo?.first { $0.label != nil } ?? r.labelInfo?.first
        if let l = PlatformSupport.nonEmpty(info?.label?.name) { c.tags.label = l }
        if let n = PlatformSupport.nonEmpty(info?.catalogNumber) { c.tags.catalogNumber = n }
        if let g = r.genres?.max(by: { ($0.count ?? 0) < ($1.count ?? 0) }) { c.tags.genre = g.name }
        if c.tags.releaseDate == nil { c.tags.releaseDate = PlatformSupport.date(r.date) }
        return c
    }
}
