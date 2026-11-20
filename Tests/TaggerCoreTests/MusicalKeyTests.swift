import Testing
@testable import TaggerCore

@Suite struct MusicalKeyTests {
    @Test(arguments: ["A min", "Am", "A minor", "a min"])
    func aMinor(s: String) { #expect(MusicalKey.camelot(from: s) == "8A") }

    @Test(arguments: ["C maj", "C", "C major", "CMaj"])
    func cMajor(s: String) { #expect(MusicalKey.camelot(from: s) == "8B") }

    @Test(arguments: ["F# min", "Gb min", "F#m", "F♯ minor"])
    func fSharpMinor(s: String) { #expect(MusicalKey.camelot(from: s) == "11A") }

    @Test func others() {
        #expect(MusicalKey.camelot(from: "Bb maj") == "6B")
        #expect(MusicalKey.camelot(from: "Abm") == "1A")
        #expect(MusicalKey.camelot(from: "8a") == "8A")
        #expect(MusicalKey.camelot(from: "12B") == "12B")
    }

    @Test(arguments: ["", "garbage", "H min", "A weird", "13A"])
    func garbage(s: String) { #expect(MusicalKey.camelot(from: s) == nil) }
}
