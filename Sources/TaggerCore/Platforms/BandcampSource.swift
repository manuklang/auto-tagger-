import Foundation
import SwiftSoup

public struct BandcampSource: PlatformSource {
    public let id = PlatformID.bandcamp
    private let http: HTTPClient

    public init(http: HTTPClient) { self.http = http }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        let text = [PlatformSupport.searchArtist(q), PlatformSupport.searchTitle(q)].compactMap { $0 }.joined(separator: " ")
        var req = URLRequest(url: URL(string: "https://bandcamp.com/api/bcsearch_public_api/1/autocomplete_elastic")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["search_text": text, "search_filter": "t", "full_page": false, "fan_id": NSNull()]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try Self.parseSearch(try await PlatformSupport.fetch(http, req))
    }

    public func complete(_ c: TrackCandidate) async throws -> TrackCandidate {
        guard let url = c.detailURL else { return c }
        let data: Data
        do { data = try await PlatformSupport.fetch(http, URLRequest(url: url)) }
        catch is CancellationError { throw CancellationError() }
        catch { return c }   // details are optional
        return (try? Self.parseDetail(data, into: c)) ?? c
    }

    // MARK: Parsing

    private struct Response: Decodable { let auto: Auto }
    private struct Auto: Decodable { let results: [Item] }
    private struct Item: Decodable {
        let type: String?
        let id: Int?
        let name: String?
        let band_name: String?
        let album_name: String?
        let item_url_path: String?
        let img: String?
    }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let resp = try PlatformSupport.decode(Response.self, from: data)
        return resp.auto.results.compactMap { it in
            guard it.type == nil || it.type == "t", let id = it.id, let name = PlatformSupport.nonEmpty(it.name) else { return nil }
            // Uploads are usually named "Artist - Title (Mix)"; the band is then often just the label/uploader.
            var artist = PlatformSupport.nonEmpty(it.band_name)
            var full = name
            if let r = name.range(of: " - "), let prefix = PlatformSupport.nonEmpty(String(name[..<r.lowerBound])),
               let rest = PlatformSupport.nonEmpty(String(name[r.upperBound...])) {
                artist = prefix; full = rest
            }
            let split = PlatformSupport.splitTrailingMix(full)
            let artists = artist.map { [$0] } ?? []
            var tags = TrackTags()
            tags.title = full
            tags.artist = artist
            tags.album = PlatformSupport.nonEmpty(it.album_name)
            tags.url = it.item_url_path
            let cover = it.img.flatMap(PlatformSupport.nonEmpty)
                .map { $0.replacingOccurrences(of: "_\\d+\\.jpg$", with: "_10.jpg", options: .regularExpression) }
                .flatMap(URL.init(string:))
            return TrackCandidate(platform: .bandcamp, id: String(id), tags: tags, title: split.title, mix: split.mix,
                                  artists: artists, duration: nil, coverURL: cover,
                                  detailURL: it.item_url_path.flatMap(URL.init(string:)))
        }
    }

    /// Track page: release date, genre (discover category, else first tag), label, album, duration and cover from `ld+json`.
    public static func parseDetail(_ data: Data, into base: TrackCandidate) throws -> TrackCandidate {
        let doc = try PlatformSupport.htmlDocument(data)
        guard let script = try? doc.select("script[type=application/ld+json]").first(),
              let ld = try? JSONSerialization.jsonObject(with: Data(script.data().utf8)) as? [String: Any]
        else { throw PlatformError.unexpectedFormat("ld+json") }

        var c = base
        func name(_ key: String) -> String? { PlatformSupport.nonEmpty((ld[key] as? [String: Any])?["name"] as? String) }
        if let d = PlatformSupport.dayMonthYear(ld["datePublished"] as? String) ?? PlatformSupport.date(ld["datePublished"] as? String) {
            c.tags.releaseDate = d
        }
        if let album = name("inAlbum") { c.tags.album = album }
        let publisher = ld["publisher"] as? [String: Any]
        if let label = PlatformSupport.nonEmpty(publisher?["name"] as? String), label != name("byArtist") { c.tags.label = label }
        if let slug = (publisher?["genre"] as? String)?.split(separator: "/").last {
            c.tags.genre = slug.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
        } else if let first = (ld["keywords"] as? [String])?.compactMap(PlatformSupport.nonEmpty).first {
            c.tags.genre = first
        }
        if let secs = isoDuration(ld["duration"] as? String) { c.duration = secs }
        let image = (ld["image"] as? String) ?? (ld["image"] as? [String])?.first
        if let url = image.flatMap(URL.init(string:)) { c.coverURL = url }
        return c
    }

    /// Bandcamp writes "P00H02M03S".
    static func isoDuration(_ s: String?) -> TimeInterval? {
        guard let s, s.hasPrefix("P") else { return nil }
        func part(_ unit: String) -> Double {
            guard let r = s.range(of: "(\\d+)\(unit)", options: .regularExpression) else { return 0 }
            return Double(s[r].dropLast()) ?? 0
        }
        let total = part("H") * 3600 + part("M") * 60 + part("S")
        return total > 0 ? total : nil
    }
}
