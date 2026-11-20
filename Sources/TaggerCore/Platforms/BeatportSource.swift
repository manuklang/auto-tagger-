import Foundation
import SwiftSoup

/// Beatport: tracks come from the Next.js `__NEXT_DATA__` payload of the search page.
public struct BeatportSource: PlatformSource {
    public let id = PlatformID.beatport
    private let http: HTTPClient

    public init(http: HTTPClient) { self.http = http }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        let term = [PlatformSupport.searchArtist(q), PlatformSupport.searchTitle(q)].compactMap { $0 }.joined(separator: " ")
        let url = PlatformSupport.url("https://www.beatport.com/search/tracks", [("q", term)])
        return try Self.parseSearch(try await PlatformSupport.fetch(http, URLRequest(url: url)))
    }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        try BeatportFamily.parseSearch(data, platform: .beatport, baseURL: "https://www.beatport.com")
    }
}

/// Shared parser for Beatport and Beatsource (identical Next.js structure).
enum BeatportFamily {
    private typealias JSON = [String: Any]

    static func parseSearch(_ data: Data, platform: PlatformID, baseURL: String) throws -> [TrackCandidate] {
        let doc = try PlatformSupport.htmlDocument(data)
        guard let script = try? doc.select("script#__NEXT_DATA__").first() else { throw PlatformError.unexpectedFormat("__NEXT_DATA__") }
        let json = script.data()
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { throw PlatformError.unexpectedFormat("__NEXT_DATA__ json") }
        guard let tracks = findTracks(root) else { throw PlatformError.unexpectedFormat("tracks") }
        return tracks.compactMap { candidate($0, platform: platform, baseURL: baseURL) }
    }

    // MARK: Locating the tracks array

    private static func looksLikeTracks(_ any: Any?) -> [JSON]? {
        guard let arr = any as? [Any], !arr.isEmpty else { return nil }
        let dicts = arr.compactMap { $0 as? JSON }
        let isTrack: (JSON) -> Bool = { ($0["track_name"] != nil || $0["name"] != nil) && $0.keys.contains("bpm") }
        return dicts.contains(where: isTrack) ? dicts : nil
    }

    /// Returns the tracks (possibly empty for a legitimate empty result), or nil when no tracks structure exists.
    private static func findTracks(_ root: Any) -> [JSON]? {
        var sawEmpty = false
        // Documented location: props.pageProps.dehydratedState.queries[*].state.data.data
        if let queries = ((((root as? JSON)?["props"] as? JSON)?["pageProps"] as? JSON)?["dehydratedState"] as? JSON)?["queries"] as? [Any] {
            // Prefer queries whose key mentions "search" over other tracks-like queries (recommendations etc.).
            let isSearch: (Any) -> Bool = { q in
                ((q as? JSON)?["queryKey"]).map { "\($0)".lowercased().contains("search") } ?? false
            }
            for q in queries.filter(isSearch) + queries.filter({ !isSearch($0) }) {
                guard let data = ((q as? JSON)?["state"] as? JSON)?["data"] else { continue }
                let options: [Any?] = [(data as? JSON)?["data"], (data as? JSON)?["tracks"], data]
                for candidate in options {
                    if let t = looksLikeTracks(candidate) { return t }
                    if let arr = candidate as? [Any], arr.isEmpty, (data as? JSON)?["data"] != nil { sawEmpty = true }
                }
            }
        }
        if let t = deepSearch(root) { return t }
        return sawEmpty ? [] : nil
    }

    private static func deepSearch(_ node: Any) -> [JSON]? {
        if let t = looksLikeTracks(node) { return t }
        if let dict = node as? JSON {
            for key in dict.keys.sorted() { if let t = deepSearch(dict[key] as Any) { return t } }
        } else if let arr = node as? [Any] {
            for el in arr { if let t = deepSearch(el) { return t } }
        }
        return nil
    }

    // MARK: Mapping

    private static func string(_ v: Any?) -> String? {
        if let s = v as? String { return PlatformSupport.nonEmpty(s) }
        if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
        return nil
    }

    /// A name from a string, a `{name|*_name}` object, or the first element of an array of those.
    private static func named(_ v: Any?) -> String? {
        if let s = v as? String { return PlatformSupport.nonEmpty(s) }
        if let d = v as? JSON {
            for k in ["name", "genre_name", "label_name", "artist_name", "release_name", "key_name", "sub_genre_name"] {
                if let s = string(d[k]) { return s }
            }
        }
        if let a = v as? [Any] { return a.compactMap { named($0) }.first }
        return nil
    }

    /// Artist names without Beatport's "(OZ)"-style disambiguation suffix, de-duplicated in order.
    private static func names(_ v: Any?) -> [String] {
        let raw: [String] = (v as? [Any]).map { $0.compactMap { named($0) } } ?? named(v).map { [$0] } ?? []
        return dedupe(raw)
    }

    private static func dedupe(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.compactMap { n -> String? in
            let clean = n.replacingOccurrences(of: "\\s*\\([A-Z]{2}\\)$", with: "", options: .regularExpression)
            return PlatformSupport.nonEmpty(clean).flatMap { seen.insert($0).inserted ? $0 : nil }
        }
    }

    private static func coverURL(release: JSON?, track: JSON) -> URL? {
        func size(_ s: String) -> String { s.replacingOccurrences(of: "{w}", with: "1400").replacingOccurrences(of: "{h}", with: "1400") }
        let image = release?["image"] as? JSON
        let raw = [release?["release_image_dynamic_uri"], image?["dynamic_uri"], release?["release_image_uri"], image?["uri"],
]
            .compactMap { string($0) }.first
        return raw.flatMap { URL(string: size($0)) }
    }

    private static func candidate(_ t: JSON, platform: PlatformID, baseURL: String) -> TrackCandidate? {
        guard let name = PlatformSupport.nonEmpty(string(t["track_name"]) ?? string(t["name"])),
              let id = string(t["track_id"]) ?? string(t["id"]) else { return nil }
        let mix = string(t["mix_name"])
        // Remixers are delivered inside artists[] with artist_type_name "Remixer" / "Beatsource Remixer".
        let entries = (t["artists"] as? [Any])?.compactMap { $0 as? JSON } ?? []
        let isRemixer: (JSON) -> Bool = { (string($0["artist_type_name"]) ?? "").lowercased().contains("remixer") }
        var artists = names(entries.filter { !isRemixer($0) })
        let remixers = names(entries.filter(isRemixer) + ((t["remixers"] as? [Any])?.compactMap { $0 as? JSON } ?? []))
        if artists.isEmpty { artists = names(entries.isEmpty ? (t["artists"] as Any) : entries) }
        let release = t["release"] as? JSON
        let url = URL(string: "\(baseURL)/track/\(string(t["slug"]) ?? PlatformSupport.slug(name))/\(id)")

        var tags = TrackTags()
        // Bare "Extended" / "Original" behave like "Extended Mix" / "Original Mix".
        var fullMix = mix
        if let m = mix, ["extended", "original", "radio", "club", "dub"].contains(m.lowercased()) { fullMix = m + " Mix" }
        let isOriginal = fullMix.map { $0.lowercased() == "original mix" } ?? true
        tags.title = isOriginal ? name : "\(name) (\(fullMix ?? ""))"
        tags.artist = PlatformSupport.joinArtists(artists)
        tags.remixer = PlatformSupport.joinArtists(remixers)
        tags.album = named(release)
        tags.label = named(t["label"])
        tags.genre = named(t["genre"])
        tags.style = named(t["sub_genre"])
        tags.bpm = PlatformSupport.bpmString(t["bpm"])
        tags.key = PlatformSupport.normalizeKey(named(t["key_name"]) ?? named(t["key"]))
        tags.releaseDate = PlatformSupport.date(string(t["publish_date"]) ?? string(t["new_release_date"]) ?? string(t["release_date"]))
        tags.isrc = string(t["isrc"])
        tags.catalogNumber = string(t["catalog_number"]) ?? string(release?["catalog_number"])
        tags.trackNumber = string(t["track_number"])
        tags.url = url?.absoluteString

        var duration: TimeInterval?
        // `length` is milliseconds in the real payload; `length_ms` or "m:ss" strings in other shapes.
        if let ms = ((t["length_ms"] ?? t["length"]) as? NSNumber)?.doubleValue, ms > 0 { duration = ms / 1000 }
        else { duration = PlatformSupport.clock(string(t["length"])) }

        return TrackCandidate(platform: platform, id: id, tags: tags, title: name, mix: mix, artists: artists, duration: duration,
                              coverURL: coverURL(release: release, track: t), detailURL: url)
    }
}
