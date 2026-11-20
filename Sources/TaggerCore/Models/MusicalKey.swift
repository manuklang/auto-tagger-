import Foundation

public enum KeyFormat: String, Codable, Sendable {
    case original, camelot
}

public enum MusicalKey {
    // Indexed by pitch class (C = 0 ... B = 11).
    private static let minor = ["5A", "12A", "7A", "2A", "9A", "4A", "11A", "6A", "1A", "8A", "3A", "10A"]
    private static let major = ["8B", "3B", "10B", "5B", "12B", "7B", "2B", "9B", "4B", "11B", "6B", "1B"]
    private static let naturals: [Character: Int] = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11]

    /// Camelot code ("8A") for a key such as "A min", "Am", "F# minor", "C"; nil if unrecognised.
    public static func camelot(from input: String) -> String? {
        let s = input.trimmingCharacters(in: .whitespaces).lowercased()
        guard !s.isEmpty else { return nil }

        // Already Camelot.
        if let last = s.last, last == "a" || last == "b",
           let n = Int(s.dropLast()), (1...12).contains(n) {
            return "\(n)\(last.uppercased())"
        }

        var chars = Array(s)
        guard var pc = naturals[chars.removeFirst()] else { return nil }
        if let c = chars.first {
            if c == "#" || c == "♯" { pc += 1; chars.removeFirst() }
            else if c == "b" || c == "♭" { pc -= 1; chars.removeFirst() }
        }
        pc = (pc + 12) % 12
        let mode = String(chars).trimmingCharacters(in: .whitespaces)
        switch mode {
        case "", "maj", "major": return major[pc]
        case "m", "min", "minor": return minor[pc]
        default: return nil
        }
    }
}
