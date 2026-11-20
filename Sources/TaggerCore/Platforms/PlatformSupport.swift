import Foundation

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
}
