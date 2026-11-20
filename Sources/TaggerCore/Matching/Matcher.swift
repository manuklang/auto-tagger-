import Foundation

public struct Matcher: Sendable {
    public var threshold: Double
    public var durationTolerance: TimeInterval?

    public init(threshold: Double = 0.85, durationTolerance: TimeInterval? = nil) {
        self.threshold = threshold
        self.durationTolerance = durationTolerance
    }

    public func score(_ q: TrackQuery, _ c: TrackCandidate) -> Double {
        if let tol = durationTolerance, let qd = q.duration, let cd = c.duration, abs(qd - cd) > tol {
            return 0
        }
        let candTitle = Self.comparisonTitle(c)
        let titleScore = Self.jaroWinkler(Normalize.baseTitle(q.title), Normalize.baseTitle(candTitle))

        let base: Double
        if let qa = q.artist, !Normalize.splitArtists(qa).isEmpty {
            let artistScore = Self.artistScore(Normalize.splitArtists(qa), c.artists.flatMap(Normalize.splitArtists))
            base = 0.6 * titleScore + 0.4 * artistScore
        } else {
            base = titleScore
        }

        let qMix = Self.effectiveMix(Normalize.mix(q.title))
        let cMix = Self.effectiveMix(Normalize.mix(candTitle))
        let adjusted = base + (qMix == cMix ? 0.05 : -0.1)
        return min(1, max(0, adjusted))
    }

    public func best(_ q: TrackQuery, in candidates: [TrackCandidate]) -> TrackCandidate? {
        var bestCandidate: TrackCandidate?
        var bestScore = -1.0
        for c in candidates {
            let s = score(q, c)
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
        guard let mix = c.mix, !mix.isEmpty else { return c.title }
        if Normalize.mix(c.title) != nil { return c.title }
        if c.title.lowercased().contains(mix.lowercased()) { return c.title }
        return "\(c.title) (\(mix))"
    }

    private static func artistScore(_ query: [String], _ candidate: [String]) -> Double {
        guard !candidate.isEmpty else { return 0 }
        var best = 0.0
        for qa in query {
            for ca in candidate {
                if qa == ca { return 1 }
                best = max(best, jaroWinkler(qa, ca))
            }
        }
        if best >= 0.95 { return 1 }
        return best < 0.8 ? 0 : best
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
