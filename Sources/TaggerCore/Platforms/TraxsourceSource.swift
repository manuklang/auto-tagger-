import Foundation
import SwiftSoup

public struct TraxsourceSource: PlatformSource {
    public let id = PlatformID.traxsource
    private let http: HTTPClient
    static let base = "https://www.traxsource.com"

    public init(http: HTTPClient) { self.http = http }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        let term = [PlatformSupport.searchArtist(q), PlatformSupport.searchTitle(q)].compactMap { $0 }.joined(separator: " ")
        let url = PlatformSupport.url("\(Self.base)/search/tracks", [("term", term)])
        return try Self.parseSearch(try await PlatformSupport.fetch(http, URLRequest(url: url)))
    }

    /// Catalog number and a large cover come from the release page.
    public func complete(_ c: TrackCandidate) async throws -> TrackCandidate {
        guard let url = c.detailURL else { return c }
        let data: Data
        do { data = try await PlatformSupport.fetch(http, URLRequest(url: url)) }
        catch is CancellationError { throw CancellationError() }
        catch { return c }   // details are optional
        return (try? Self.parseDetail(data, into: c)) ?? c
    }

    // MARK: Parsing

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let doc = try PlatformSupport.htmlDocument(data)
        guard let rows = try? doc.select("div.trk-row") else { throw PlatformError.unexpectedFormat("div.trk-row") }
        return rows.array().compactMap { try? candidate($0) }
    }

    private static func text(_ row: Element, _ selector: String) -> String? {
        PlatformSupport.nonEmpty((try? row.select(selector).first()?.text()) ?? nil)
    }

    private static func candidate(_ row: Element) throws -> TrackCandidate? {
        guard let a = try row.select(".title a").first() else { return nil }
        let title = PlatformSupport.nonEmpty(a.ownText())
        let mix = text(row, ".title .version")
        guard let title else { return nil }
        let href = try a.attr("href")
        var id = try row.attr("data-trid")
        if id.isEmpty, let r = href.range(of: "/track/(\\d+)", options: .regularExpression) {
            id = String(href[r]).replacingOccurrences(of: "/track/", with: "")
        }
        guard !id.isEmpty else { return nil }

        var artists = try row.select(".artists a").array().compactMap { PlatformSupport.nonEmpty(try? $0.text()) }
        if artists.isEmpty, let raw = text(row, ".artists") {
            artists = raw.split(separator: ",").compactMap { PlatformSupport.nonEmpty(String($0)) }
        }

        var key: String?, bpm: String?
        if let k = text(row, ".key"), let b = text(row, ".bpm") {
            key = PlatformSupport.normalizeKey(k); bpm = PlatformSupport.bpmString(b)
        } else if let kb = text(row, ".key-bpm") {
            let parts = splitKeyBPM(kb); key = parts.key; bpm = parts.bpm
        }

        var tags = TrackTags()
        tags.title = (mix == nil || mix?.lowercased() == "original mix") ? title : "\(title) (\(mix ?? ""))"
        tags.artist = PlatformSupport.joinArtists(artists)
        tags.label = text(row, ".label")
        tags.genre = text(row, ".genre")
        tags.bpm = bpm
        tags.key = key
        tags.releaseDate = PlatformSupport.date(text(row, ".r-date"))

        let release = try row.select("a[href^=/title/]").first().map { try $0.attr("href") }
        let detail = PlatformSupport.absoluteURL(release, base: base)
        let track = PlatformSupport.absoluteURL(href, base: base)
        tags.url = (track ?? detail)?.absoluteString
        let cover = try row.select("img").first().map { try $0.attr("src") }
            .flatMap { PlatformSupport.nonEmpty($0) }
            .map { $0.replacingOccurrences(of: "w=\\d+", with: "w=1000", options: .regularExpression) }
            .flatMap { PlatformSupport.absoluteURL($0, base: base) }

        return TrackCandidate(platform: .traxsource, id: id, tags: tags, title: title, mix: mix, artists: artists,
                              duration: PlatformSupport.clock(text(row, ".duration")), coverURL: cover, detailURL: detail ?? track)
    }

    /// "Amin - 125", "F#maj · 126", "Fm 125" -> key and bpm.
    static func splitKeyBPM(_ s: String) -> (key: String?, bpm: String?) {
        guard let r = s.range(of: "(\\d{2,3}(?:\\.\\d+)?)\\s*(?:bpm)?\\s*$", options: [.regularExpression, .caseInsensitive]) else {
            return (PlatformSupport.normalizeKey(s), nil)
        }
        let bpm = s[r].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "bpm", with: "", options: .caseInsensitive)
        let keyPart = s[..<r.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " -–—·|/,"))
        return (PlatformSupport.normalizeKey(keyPart), PlatformSupport.bpmString(bpm))
    }

    public static func parseDetail(_ data: Data, into base: TrackCandidate) throws -> TrackCandidate {
        let doc = try PlatformSupport.htmlDocument(data)
        var c = base
        if let og = try? doc.select("meta[property=og:image]").first()?.attr("content"),
           let url = PlatformSupport.absoluteURL(og, base: Self.base) { c.coverURL = url }
        let body = (try? doc.body()?.text()) ?? ""
        if let r = body.range(of: "Catalog(?:\\s*(?:#|No\\.?|Number))?\\s*:\\s*([A-Za-z0-9][A-Za-z0-9._\\-/]*)", options: .regularExpression) {
            let token = body[r].components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
            if let cat = PlatformSupport.nonEmpty(token) { c.tags.catalogNumber = cat }
        }
        return c
    }
}
