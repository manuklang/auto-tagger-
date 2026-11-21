import Foundation

public struct Matcher: Sendable {
    public var threshold: Double
    public var durationTolerance: TimeInterval?

    public init(threshold: Double = 0.85, durationTolerance: TimeInterval? = nil) {
        self.threshold = threshold
        self.durationTolerance = durationTolerance
    }

    public func score(_ q: TrackQuery, _ c: TrackCandidate) -> Double {
        min(1, max(0, rawScore(q, c)))
    }

    /// Unclamped, so that `best` can still rank candidates that would all clamp to 1.
    private func rawScore(_ q: TrackQuery, _ c: TrackCandidate) -> Double {
        if let tol = durationTolerance, let qd = q.duration, let cd = c.duration, abs(qd - cd) > tol {
            return 0
        }
        let qBase = Normalize.baseTitle(q.title)
        guard !qBase.isEmpty else { return 0 }
        let candTitle = Self.comparisonTitle(c)
        let cBase = Normalize.baseTitle(candTitle)

        var titleScore = Self.jaroWinkler(qBase, cBase)
        if Self.numberTokens(qBase) != Self.numberTokens(cBase) { titleScore = 0 }

        let qMix = Self.effectiveMix(Normalize.mix(q.title))
        let cMix = Self.effectiveMix(Normalize.mix(candTitle))
        guard let delta = Self.mixAdjustment(query: qMix, candidate: cMix) else { return 0 }

        let queryArtists = q.artist.map(Normalize.splitArtists) ?? []
        let candArtists = c.artists.flatMap(Normalize.splitArtists)
        if queryArtists.isEmpty || candArtists.isEmpty {
            // Without artists on either side only an exact base title with matching, known durations counts:
            // a bare title ("Intro") says nothing about which release is meant.
            guard qBase == cBase, let qd = q.duration, let cd = c.duration, abs(qd - cd) <= 3 else { return 0 }
            return titleScore + min(0, delta)
        }
        let artist = Self.artistScore(queryArtists, candArtists)
        // Never accept a candidate whose artist has nothing in common, however loose the threshold.
        guard artist > 0 else { return 0 }
        return 0.6 * titleScore + 0.4 * artist + delta
    }

    public func best(_ q: TrackQuery, in candidates: [TrackCandidate]) -> TrackCandidate? {
        var bestCandidate: TrackCandidate?
        var bestScore = -1.0
        for c in candidates {
            let s = rawScore(q, c)
            if s >= threshold, s > bestScore { bestScore = s; bestCandidate = c }
        }
        return bestCandidate
    }

    // MARK: - Helpers

    /// nil and "original mix" are both the neutral mix.
    private static func effectiveMix(_ m: String?) -> String {
        guard let m, m != "original mix" else { return "" }
        return m
    }

    private static func comparisonTitle(_ c: TrackCandidate) -> String {
        guard var mix = c.mix?.trimmingCharacters(in: .whitespaces), !mix.isEmpty else { return c.title }
        // Platforms like Beatport deliver bare "Extended" / "Original": same as "Extended Mix" / "Original Mix".
        if ["extended", "original", "radio", "club", "dub"].contains(mix.lowercased()) { mix += " Mix" }
        if Normalize.mix(c.title) != nil { return c.title }
        if c.title.lowercased().contains(mix.lowercased()) { return c.title }
        return "\(c.title) (\(mix))"
    }

    /// nil result = candidate rejected (different explicit mix).
    private static func mixAdjustment(query q: String, candidate c: String) -> Double? {
        let ext = "extended mix"
        switch (q.isEmpty, c.isEmpty) {
        case (true, true): return 0
        case (true, false): return c == ext ? -0.03 : -0.25
        case (false, true): return q == ext ? -0.03 : -0.25
        case (false, false): return q == c ? 0.05 : nil
        }
    }

    private static let romans: Set<String> = ["i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x"]

    private static func numberTokens(_ s: String) -> Set<String> {
        Set(s.split(separator: " ").map(String.init).filter {
            romans.contains($0) || $0.allSatisfy(\.isNumber)
        })
    }

    /// Full credit only for an exact normalized artist match; near-identical names get 0.8 x similarity
    /// when extremely close (typos), otherwise nothing.
    private static func artistScore(_ query: [String], _ candidate: [String]) -> Double {
        var best = 0.0
        for qa in query {
            for ca in candidate {
                if qa == ca { return 1 }
                best = max(best, jaroWinkler(qa, ca))
            }
        }
        return best >= 0.97 ? best * 0.8 : 0
    }

    static func jaroWinkler(_ a: String, _ b: String) -> Double {
        let s1 = Array(a), s2 = Array(b)
        if s1.isEmpty && s2.isEmpty { return 1 }
        if s1.isEmpty || s2.isEmpty { return 0 }
        if s1 == s2 { return 1 }
        let window = max(0, max(s1.count, s2.count) / 2 - 1)
        var m1 = [Bool](repeating: false, count: s1.count)
        var m2 = [Bool](repeating: false, count: s2.count)
        var matches = 0
        for i in 0..<s1.count {
            let lo = max(0, i - window), hi = min(s2.count - 1, i + window)
            if lo > hi { continue }
            for j in lo...hi where !m2[j] && s1[i] == s2[j] {
                m1[i] = true; m2[j] = true; matches += 1; break
            }
        }
        if matches == 0 { return 0 }
        var transpositions = 0, k = 0
        for i in 0..<s1.count where m1[i] {
            while !m2[k] { k += 1 }
            if s1[i] != s2[k] { transpositions += 1 }
            k += 1
        }
        let m = Double(matches)
        let jaro = (m / Double(s1.count) + m / Double(s2.count) + (m - Double(transpositions) / 2) / m) / 3
        var prefix = 0
        for (x, y) in zip(s1, s2) { if x == y && prefix < 4 { prefix += 1 } else { break } }
        return jaro + Double(prefix) * 0.1 * (1 - jaro)
    }
}
