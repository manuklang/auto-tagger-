import Foundation
import SwiftSoup

/// Small helpers shared by the JSON-API platform sources.
enum PlatformSupport {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
    }

    /// Builds `base?k=v&…` with strict percent-encoding (so a literal `+` or `&` in a value survives).
    static func url(_ base: String, _ items: [(String, String)]) -> URL {
        let query = items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        // Callers pass constant, valid base URLs.
        return URL(string: query.isEmpty ? base : "\(base)?\(query)")!
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw PlatformError.unexpectedFormat(String(describing: type)) }
    }

    /// Title for search queries: mix designation and noise removed.
    static func searchTitle(_ q: TrackQuery) -> String {
        let base = Normalize.baseTitle(q.title)
        return base.isEmpty ? q.title : base
    }

    /// First artist of the query (platform fielded searches choke on "A & B feat. C").
    static func searchArtist(_ q: TrackQuery) -> String? {
        guard let a = q.artist, !a.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return Normalize.splitArtists(a).first ?? a
    }

    static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    /// A track number TagLib stores as a number: "3" or "3/12". Vinyl positions ("A1", "1-2") are rejected.
    static func trackNumber(_ s: String?) -> String? {
        guard let t = nonEmpty(s), t.range(of: "^\\d+(/\\d+)?$", options: .regularExpression) != nil else { return nil }
        return t
    }

    /// Accepts `YYYY`, `YYYY-MM`, `YYYY-MM-DD` and ISO timestamps; strips Discogs-style `-00` parts.
    /// Returns nil for anything else.
    static func date(_ raw: String?) -> String? {
        guard var s = nonEmpty(raw) else { return nil }
        if let t = s.firstIndex(of: "T") { s = String(s[..<t]) }
        while s.hasSuffix("-00") { s.removeLast(3) }
        return s.range(of: "^\\d{4}(-\\d{2}(-\\d{2})?)?$", options: .regularExpression) != nil ? s : nil
    }

    /// Discogs disambiguates names with " (2)" and marks ANVs with a trailing "*".
    static func discogsName(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        t = t.replacingOccurrences(of: "\\s*\\(\\d+\\)$", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\*$", with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Joins artist names as "A & B" for the artist tag.
    static func joinArtists(_ names: [String]) -> String? {
        names.isEmpty ? nil : names.joined(separator: " & ")
    }

    // MARK: Web scraping helpers

    /// Cloudflare (and similar) interstitial markers.
    static func isChallengePage(_ html: String) -> Bool {
        let h = html.lowercased()
        return h.contains("challenges.cloudflare.com") || h.contains("<title>just a moment")
            || h.contains("cf-chl-") || h.contains("attention required! | cloudflare")
    }

    /// Parses a scraped page. Empty input -> `unexpectedFormat("empty")`; a bot-challenge page -> `unexpectedFormat("blocked")`.
    static func htmlDocument(_ data: Data) throws -> Document {
        let html = String(decoding: data, as: UTF8.self)
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PlatformError.unexpectedFormat("empty") }
        if isChallengePage(html) { throw PlatformError.unexpectedFormat("blocked") }
        do { return try SwiftSoup.parse(html) }
        catch { throw PlatformError.unexpectedFormat("html") }
    }

    /// Fetches a scraped page; a 403/503 (bot challenge, after the client's one retry) becomes `unexpectedFormat("blocked")`.
    static func fetch(_ http: HTTPClient, _ request: URLRequest) async throws -> Data {
        do { return try await http.data(request) }
        catch HTTPError.status(let code) where code == 403 || code == 503 { throw PlatformError.unexpectedFormat("blocked") }
    }

    /// Normalizes "A Minor", "Eb Major", "F#m", "Amin", "Bb" to "A min" / "Eb maj" / "F# min" / "A min" / "Bb maj".
    static func normalizeKey(_ raw: String?) -> String? {
        guard let text = nonEmpty(raw)?.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b") else { return nil }
        let chars = Array(text)
        guard let first = chars.first, "ABCDEFGabcdefg".contains(first) else { return nil }
        var note = String(first).uppercased()
        var i = 1
        if i < chars.count, chars[i] == "#" || chars[i] == "b" { note.append(chars[i]); i += 1 }
        let mode = String(chars[i...]).trimmingCharacters(in: .whitespaces).lowercased()
        switch mode {
        case "", "maj", "major": return "\(note) maj"
        case "m", "min", "minor": return "\(note) min"
        default: return nil
        }
    }

    private static let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
                                 "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]

    /// "21 Dec 2018" / "11 May 2023 00:00:00 GMT" -> "2018-12-21" / "2023-05-11".
    static func dayMonthYear(_ raw: String?) -> String? {
        guard let s = nonEmpty(raw),
              let r = s.range(of: "(\\d{1,2})\\s+([A-Za-z]{3})[a-z]*\\.?\\s+(\\d{4})", options: .regularExpression) else { return nil }
        let parts = s[r].split(whereSeparator: { $0 == " " || $0 == "." }).map(String.init)
        guard parts.count >= 3, let d = Int(parts[0]), let m = months[parts[1].prefix(3).lowercased()] else { return nil }
        return "\(parts[2])-\(m < 10 ? "0" : "")\(m)-\(d < 10 ? "0" : "")\(d)"
    }

    /// "6:13" / "1:02:03" -> seconds.
    static func clock(_ raw: String?) -> TimeInterval? {
        guard let s = nonEmpty(raw) else { return nil }
        let nums = s.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (2...3).contains(nums.count), nums.allSatisfy({ $0 != nil }) else { return nil }
        return TimeInterval(nums.compactMap { $0 }.reduce(0) { $0 * 60 + $1 })
    }

    /// Integer BPM string from a number or numeric string; nil for 0/garbage.
    static func bpmString(_ raw: Any?) -> String? {
        let value: Double?
        if let n = raw as? NSNumber { value = n.doubleValue }
        else if let s = raw as? String { value = Double(s.trimmingCharacters(in: .whitespaces)) }
        else { value = nil }
        guard let v = value, v.isFinite, v >= 30, v < 400 else { return nil }
        return String(Int(v.rounded()))
    }

    /// Splits trailing "(Mix)" / "[Mix]" groups off a title: "Losing It (Aleo Edit) [Clean]" -> ("Losing It", "Aleo Edit").
    static func splitTrailingMix(_ title: String) -> (title: String, mix: String?) {
        var rest = title.trimmingCharacters(in: .whitespaces)
        var groups: [String] = []
        while let r = rest.range(of: "\\s*[\\(\\[][^()\\[\\]]*[\\)\\]]\\s*$", options: .regularExpression) {
            let group = rest[r].trimmingCharacters(in: CharacterSet(charactersIn: " ()[]"))
            groups.insert(group, at: 0)
            rest = String(rest[..<r.lowerBound])
        }
        let mix = groups.first { g in
            let l = g.lowercased()
            return !g.isEmpty && !(l.hasPrefix("feat") || l.hasPrefix("ft.") || l.hasPrefix("ft ") || l.hasPrefix("with "))
        }
        guard mix != nil, !rest.trimmingCharacters(in: .whitespaces).isEmpty else { return (title.trimmingCharacters(in: .whitespaces), nil) }
        return (rest.trimmingCharacters(in: .whitespaces), mix)
    }

    /// Absolute URL for an href relative to `base` (nil for empty).
    static func absoluteURL(_ href: String?, base: String) -> URL? {
        guard let h = nonEmpty(href) else { return nil }
        if h.hasPrefix("//") { return URL(string: "https:" + h) }
        if h.hasPrefix("http") { return URL(string: h) }
        return URL(string: base + (h.hasPrefix("/") ? h : "/" + h))
    }

    static func slug(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let slug = folded.replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "track" : slug
    }
}
