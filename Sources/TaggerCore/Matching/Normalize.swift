import Foundation

public enum Normalize {
    private static let mixWords: Set<String> = [
        "mix", "edit", "remix", "dub", "version", "rework", "instrumental", "acapella", "cappella",
        "live", "vip", "bootleg", "remaster", "club", "radio", "extended", "mixed",
        "flip", "rmx", "refix", "mashup",
    ]
    private static let featPattern = "(feat|ft|featuring)"

    /// Lowercase, fold diacritics, drop apostrophes, `&` -> `and`, strip feat. parts and punctuation.
    /// Keeps explicit mix names; the neutral "original mix" is removed.
    public static func text(_ s: String) -> String {
        let cleaned = clean(removingFeat(s))
        return collapse(removeOriginalMix(cleaned))
    }

    /// Normalized mix name from a trailing " - <mix>" suffix or the last `(...)` / `[...]` group,
    /// if it looks like a mix designation.
    public static func mix(_ title: String) -> String? { splitMix(title).mix }

    /// Title with the trailing mix designation removed (if there is one), normalized via `text`.
    static func baseTitle(_ title: String) -> String { text(splitMix(title).base) }

    private static func mixName(_ raw: String) -> String? {
        let name = clean(removingFeat(raw))
        let words = name.split(separator: " ").map(String.init)
        return words.contains(where: { mixWords.contains($0) }) ? name : nil
    }

    private static func splitMix(_ title: String) -> (mix: String?, base: String) {
        if let r = title.range(of: " - ", options: .backwards),
           let name = mixName(String(title[r.upperBound...])) {
            return (name, String(title[..<r.lowerBound]))
        }
        if let g = lastGroup(in: title), let name = mixName(g.content) {
            return (name, g.remainder)
        }
        return (nil, title)
    }

    public static func splitArtists(_ s: String) -> [String] {
        var t = s.replacingOccurrences(of: "[\\(\\[\\)\\]]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\b\(featPattern)\\b\\.?", with: ",", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "&", with: ",")
        t = t.replacingOccurrences(of: "[;/]", with: ",", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s(and|x|vs\\.?|with)\\s", with: ",", options: [.regularExpression, .caseInsensitive])
        return t.split(separator: ",").map { clean(String($0)) }.map(collapse).filter { !$0.isEmpty }
    }

    // MARK: - Helpers

    private static func removingFeat(_ s: String) -> String {
        var t = s.replacingOccurrences(
            of: "[\\(\\[]\\s*\(featPattern)\\b\\.?[^\\)\\]]*[\\)\\]]", with: " ",
            options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(
            of: "\\b\(featPattern)\\b\\.?.*?(?=\\s+-\\s+|[\\(\\[]|$)", with: " ",
            options: [.regularExpression, .caseInsensitive])
        return t
    }

    private static func clean(_ s: String) -> String {
        var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        t = t.replacingOccurrences(of: "['’`´]", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "&", with: " and ")
        t = String(t.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
        return collapse(t)
    }

    private static func removeOriginalMix(_ s: String) -> String {
        s.replacingOccurrences(of: "\\boriginal mix\\b", with: " ", options: .regularExpression)
    }

    private static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private struct Group { var content: String; var remainder: String }

    private static func lastGroup(in s: String) -> Group? {
        guard let range = s.range(of: "[\\(\\[][^\\(\\)\\[\\]]*[\\)\\]]\\s*$", options: .regularExpression) else { return nil }
        let raw = String(s[range]).trimmingCharacters(in: .whitespaces)
        let content = String(raw.dropFirst().dropLast())
        return Group(content: content, remainder: String(s[s.startIndex..<range.lowerBound]))
    }
}
