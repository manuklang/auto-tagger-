import Foundation

public enum Normalize {
    private static let mixWords = ["mix", "edit", "remix", "dub", "version", "rework"]
    private static let featPattern = "(feat|ft|featuring)"

    /// Lowercase, fold diacritics, drop apostrophes, `&` -> `and`, strip feat. parts and punctuation.
    /// Keeps explicit mix names; the neutral "original mix" is removed.
    public static func text(_ s: String) -> String {
        let cleaned = clean(removingFeat(s))
        return collapse(removeOriginalMix(cleaned))
    }

    /// Normalized mix name from the last `(...)` / `[...]` group, if it looks like a mix designation.
    public static func mix(_ title: String) -> String? {
        guard let group = lastGroup(in: title) else { return nil }
        let name = clean(removingFeat(group.content))
        let words = name.split(separator: " ").map(String.init)
        guard words.contains(where: { w in mixWords.contains(w) }) else { return nil }
        return name
    }

    /// Title with the trailing mix group removed (if it is one), normalized via `text`.
    static func baseTitle(_ title: String) -> String {
        if mix(title) != nil, let group = lastGroup(in: title) {
            return text(group.remainder)
        }
        return text(title)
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
            of: "\\b\(featPattern)\\b\\.?[^\\(\\[]*", with: " ",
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
