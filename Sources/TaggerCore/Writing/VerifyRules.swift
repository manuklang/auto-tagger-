import Foundation

/// How a written text value is compared with what TagLib reads back after saving.
///
/// Observed read-back forms (TagLib 2, see the task-3 report): every format returns text verbatim, except
/// - M4A stores BPM and track number as integer atoms: "124.00" → "124", "03/12" → "3/12", "124.5" → "124";
/// - ID3v2 (MP3, WAV, AIFF) returns an ISO timestamp with a space: "2024-05-17T10:00:00" → "2024-05-17 10:00:00".
/// The rules accept exactly those lossless re-spellings and nothing that loses information.
public enum VerifyRules {
    public static func equal(_ field: TagField, written: String?, readBack: String?) -> Bool {
        let w = trimmed(written), r = trimmed(readBack)
        if w.isEmpty || r.isEmpty { return w.isEmpty && r.isEmpty }
        switch field {
        case .bpm:
            guard let wv = Double(w), let rv = Double(r), wv.isFinite, rv.isFinite else { return w == r }
            return abs(wv - rv) <= 0.01
        case .trackNumber:
            guard let wn = trackNumber(w), let rn = trackNumber(r) else { return w == r }
            return wn == rn
        case .releaseDate:
            return w.replacingOccurrences(of: "T", with: " ") == r.replacingOccurrences(of: "T", with: " ")
        default:
            return w == r
        }
    }

    private static func trimmed(_ s: String?) -> String {
        (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "n" or "n/m" with decimal digits only.
    private static func trackNumber(_ s: String) -> [Int]? {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        return numbers
    }
}
