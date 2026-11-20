import Foundation
import SwiftSoup

/// Juno Download release listing. Listing rows are releases, so `mix` stays nil.
public struct JunoSource: PlatformSource {
    public let id = PlatformID.juno
    private let http: HTTPClient
    static let base = "https://www.junodownload.com"

    public init(http: HTTPClient) { self.http = http }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        let term = [PlatformSupport.searchArtist(q), PlatformSupport.searchTitle(q)].compactMap { $0 }.joined(separator: " ")
        let url = PlatformSupport.url("\(Self.base)/search/",
                                      [("q[all][]", term), ("solrorder", "relevancy"), ("items_per_page", "50")])
        return try Self.parseSearch(try await PlatformSupport.fetch(http, URLRequest(url: url)))
    }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let doc = try PlatformSupport.htmlDocument(data)
        guard let rows = try? doc.select(".jd-listing-item") else { throw PlatformError.unexpectedFormat(".jd-listing-item") }
        return rows.array().compactMap { try? candidate($0) }
    }

    private static func candidate(_ row: Element) throws -> TrackCandidate? {
        guard let a = try row.select("a.juno-title").first(), let title = PlatformSupport.nonEmpty(try a.text()) else { return nil }
        let href = try a.attr("href")
        // Product path: /products/<slug>/<id>/
        let id = href.split(separator: "/").last(where: { $0.range(of: "^\\d+(-\\d+)?$", options: .regularExpression) != nil }).map(String.init)
        guard let id else { return nil }

        var artists = try row.select(".juno-artist a").array().compactMap { PlatformSupport.nonEmpty(try? $0.text()) }
        if artists.isEmpty, let raw = PlatformSupport.nonEmpty((try? row.select(".juno-artist").first()?.text()) ?? nil) {
            artists = raw.split(separator: "/").compactMap { PlatformSupport.nonEmpty(String($0)) }
        }

        // `.vi-text`: catalog number, release date, genre (separated by <br>).
        var lines: [String] = []
        var genre: String?
        if let meta = try row.select(".vi-text").first() {
            for node in meta.getChildNodes() {
                if let t = node as? TextNode, let s = PlatformSupport.nonEmpty(t.text()) { lines.append(s) }
                else if let e = node as? Element, e.tagName() == "a", let s = PlatformSupport.nonEmpty(try? e.text()) { genre = s }
            }
        }
        let dateLine = lines.first { PlatformSupport.dayMonthYear($0) != nil }
        let catno = lines.first { $0 != dateLine }

        var tags = TrackTags()
        tags.title = title
        tags.artist = PlatformSupport.joinArtists(artists)
        tags.label = PlatformSupport.nonEmpty((try? row.select(".juno-label a").first()?.text()) ?? nil)
            ?? PlatformSupport.nonEmpty((try? row.select(".juno-label").first()?.text()) ?? nil)
        tags.catalogNumber = catno
        tags.releaseDate = PlatformSupport.dayMonthYear(dateLine)
        tags.genre = genre
        let rowText = (try? row.text()) ?? ""
        if let r = rowText.range(of: "(\\d{2,3})\\s*BPM", options: [.regularExpression, .caseInsensitive]) {
            tags.bpm = PlatformSupport.bpmString(rowText[r].lowercased().replacingOccurrences(of: "bpm", with: ""))
        }
        let detail = PlatformSupport.absoluteURL(href, base: base)
        tags.url = detail?.absoluteString
        let cover = try row.select("img").first().map { try $0.attr("src") }
            .flatMap { PlatformSupport.nonEmpty($0) }
            .map { $0.replacingOccurrences(of: "/150/", with: "/full/") }
            .flatMap { PlatformSupport.absoluteURL($0, base: base) }

        return TrackCandidate(platform: .juno, id: id, tags: tags, title: title, mix: nil, artists: artists,
                              duration: nil, coverURL: cover, detailURL: detail)
    }
}
