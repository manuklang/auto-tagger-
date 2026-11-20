import Foundation

/// Client-credentials token, cached until shortly before it expires.
actor SpotifyTokenProvider {
    private let clientID: String
    private let secret: String
    private let http: HTTPClient
    private var cached: (token: String, expires: ContinuousClock.Instant)?

    init(clientID: String, secret: String, http: HTTPClient) {
        self.clientID = clientID; self.secret = secret; self.http = http
    }

    func token() async throws -> String {
        if let c = cached, c.expires > .now { return c.token }
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.httpBody = Data("grant_type=client_credentials".utf8)
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let basic = Data("\(clientID):\(secret)".utf8).base64EncodedString()
        req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        let parsed = try SpotifySource.parseToken(try await http.data(req))
        let lifetime = max(0, parsed.expiresIn - 60)
        cached = (parsed.token, .now + .seconds(lifetime))
        return parsed.token
    }

    func invalidate() { cached = nil }
}

public struct SpotifySource: PlatformSource {
    public let id = PlatformID.spotify
    private let http: HTTPClient
    private let tokens: SpotifyTokenProvider

    public init(clientID: String, secret: String, limiter: RateLimiter) {
        let http = HTTPClient(limiter: limiter)
        self.http = http
        self.tokens = SpotifyTokenProvider(clientID: clientID, secret: secret, http: http)
    }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        var query = "track:\(PlatformSupport.searchTitle(q))"
        if let a = PlatformSupport.searchArtist(q) { query = "artist:\(a) " + query }
        let url = PlatformSupport.url("https://api.spotify.com/v1/search",
                                      [("type", "track"), ("q", query), ("limit", "25")])
        for attempt in 0..<2 {
            var req = URLRequest(url: url)
            req.setValue("Bearer \(try await tokens.token())", forHTTPHeaderField: "Authorization")
            do {
                return try Self.parseSearch(try await http.data(req))
            } catch HTTPError.status(401) where attempt == 0 {
                await tokens.invalidate()   // expired/revoked token: fetch a new one and retry once
            }
        }
        throw HTTPError.status(401)
    }

    // MARK: Parsing

    struct Token: Equatable { let token: String; let expiresIn: Int }

    static func parseToken(_ data: Data) throws -> Token {
        struct R: Decodable { let access_token: String; let expires_in: Int? }
        let r = try PlatformSupport.decode(R.self, from: data)
        return Token(token: r.access_token, expiresIn: r.expires_in ?? 3600)
    }

    private struct Response: Decodable { let tracks: Tracks }
    private struct Tracks: Decodable { let items: [Item] }
    private struct Item: Decodable {
        let id: String
        let name: String
        let artists: [Named]
        let album: Album?
        let duration_ms: Int?
        let external_ids: ExternalIDs?
        let external_urls: ExternalURLs?
        let track_number: Int?
    }
    private struct Named: Decodable { let name: String }
    private struct Album: Decodable {
        let name: String?
        let release_date: String?
        let images: [Image]?
        let label: String?
    }
    private struct Image: Decodable { let url: String; let width: Int? }
    private struct ExternalIDs: Decodable { let isrc: String? }
    private struct ExternalURLs: Decodable { let spotify: String? }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let resp = try PlatformSupport.decode(Response.self, from: data)
        return resp.tracks.items.map { it in
            let artists = it.artists.map(\.name)
            var tags = TrackTags()
            tags.title = it.name
            tags.artist = PlatformSupport.joinArtists(artists)
            tags.album = PlatformSupport.nonEmpty(it.album?.name)
            tags.label = PlatformSupport.nonEmpty(it.album?.label)
            tags.releaseDate = PlatformSupport.date(it.album?.release_date)
            tags.isrc = PlatformSupport.nonEmpty(it.external_ids?.isrc)
            tags.trackNumber = it.track_number.map(String.init)
            tags.url = it.external_urls?.spotify
            let cover = it.album?.images?.max { ($0.width ?? 0) < ($1.width ?? 0) }
            return TrackCandidate(
                platform: .spotify, id: it.id, tags: tags, title: it.name, mix: nil, artists: artists,
                duration: it.duration_ms.map { TimeInterval($0) / 1000 },
                coverURL: cover.flatMap { URL(string: $0.url) },
                detailURL: it.external_urls?.spotify.flatMap(URL.init(string:)))
        }
    }
}
