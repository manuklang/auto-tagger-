import CTagLib
import Foundation
import Testing
@testable import TaggerCore

private let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

private func fixtureNames() -> [String] { ["silence.wav", "silence.aiff", "silence.flac", "silence.m4a", "silence.mp3"] }

private func tempCopy(of name: String) throws -> URL {
    let src = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let dst = dir.appendingPathComponent(name)
    try FileManager.default.copyItem(at: src, to: dst)
    return dst
}

@Suite struct AudioFileTests {
    @Test(arguments: fixtureNames())
    func roundTripAllFormats(name: String) throws {
        let url = try tempCopy(of: name)
        let png = try #require(Data(base64Encoded: pngBase64))
        let tags = TrackTags(title: "T", artist: "A", label: "L", genre: "Tech House",
                             bpm: "124", key: "A min", isrc: "GBABC2400001", cover: png)
        try AudioFile(url: url).write(tags, fields: Set(TagField.allCases))
        let back = try AudioFile(url: url).readTags()
        #expect(back.title == "T")
        #expect(back.artist == "A")
        #expect(back.label == "L")
        #expect(back.genre == "Tech House")
        #expect(back.bpm == "124")
        #expect(back.key == "A min")
        #expect(back.isrc == "GBABC2400001")
        #expect(back.cover != nil)
        #expect(try AudioFile(url: url).coverPixelSize() == 1)
    }

    @Test(arguments: fixtureNames())
    func allTextFieldsRoundTrip(name: String) throws {
        let url = try tempCopy(of: name)
        let tags = TrackTags(title: "Losing It (Extended Mix)", artist: "Fisher & Friend", album: "Album Ü",
                             albumArtist: "Fisher", remixer: "Some Remixer", label: "Catch & Release",
                             genre: "Tech House", style: "Minimal", bpm: "124", key: "A min",
                             releaseDate: "2024-05-17", catalogNumber: "CAR001", isrc: "GBABC2400001",
                             trackNumber: "3/12", publisher: "Publisher Ltd", url: "https://example.com/t/1")
        let fields = Set(TagField.allCases.filter { $0 != .cover })
        #expect(fields.count == 16)
        try AudioFile(url: url).write(tags, fields: fields)
        let back = try AudioFile(url: url).readTags()
        for field in fields {
            let path = try #require(field.keyPath)
            #expect(back[keyPath: path] == tags[keyPath: path], "\(field) in \(name)")
        }
    }

    private func bytes(_ url: URL) throws -> [UInt8] { [UInt8](try Data(contentsOf: url)) }
    private func hasID3v1(_ b: [UInt8]) -> Bool { b.count >= 128 && Array(b[(b.count - 128)..<(b.count - 125)]) == Array("TAG".utf8) }

    @Test func mp3WithoutID3v1StaysWithoutAndGetsV24() throws {
        let url = try tempCopy(of: "silence.mp3")
        try AudioFile(url: url).write(TrackTags(title: "T"), fields: [.title])
        let b = try bytes(url)
        #expect(Array(b[0..<3]) == Array("ID3".utf8))
        #expect(b[3] == 4)
        #expect(!hasID3v1(b))
    }

    @Test func mp3KeepsExistingID3v23() throws {
        let url = try tempCopy(of: "silence.mp3")
        let audio = try Data(contentsOf: url)
        // Empty ID3v2.3 tag header (10 bytes) in front of the audio.
        try (Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0, 0, 0, 0]) + audio).write(to: url)
        try AudioFile(url: url).write(TrackTags(title: "T", artist: "A"), fields: [.title, .artist])
        let b = try bytes(url)
        #expect(b[3] == 3)
        #expect(!hasID3v1(b))
        let back = try AudioFile(url: url).readTags()
        #expect(back.title == "T" && back.artist == "A")
    }

    @Test func mp3KeepsExistingID3v1() throws {
        let url = try tempCopy(of: "silence.mp3")
        let audio = try Data(contentsOf: url)
        try (audio + Data("TAG".utf8) + Data(count: 125)).write(to: url)
        try AudioFile(url: url).write(TrackTags(title: "T"), fields: [.title])
        #expect(hasID3v1(try bytes(url)))
        #expect(try AudioFile(url: url).readTags().title == "T")
    }

    @Test(arguments: ["silence.mp3", "silence.flac"])
    func coverWriteKeepsOtherPictures(name: String) throws {
        let url = try tempCopy(of: name)
        let png = try #require(Data(base64Encoded: pngBase64))
        // A non-front picture ("Back Cover") that must survive.
        let h = try #require(ctl_open(url.path))
        png.withUnsafeBytes { ctl_add_picture(h, $0.bindMemory(to: UInt8.self).baseAddress, png.count, "image/png", "Back Cover") }
        #expect(ctl_save(h))
        ctl_close(h)
        try AudioFile(url: url).write(TrackTags(cover: png), fields: [.cover])   // adds the front cover
        try AudioFile(url: url).write(TrackTags(cover: png), fields: [.cover])   // replaces only the front cover
        let h2 = try #require(ctl_open(url.path))
        defer { ctl_close(h2) }
        #expect(ctl_picture_count(h2, "Back Cover") == 1)
        #expect(ctl_picture_count(h2, "Front Cover") == 1)
        #expect(try AudioFile(url: url).readTags().cover != nil)
    }

    @Test(arguments: ["silence.mp3", "silence.flac", "silence.m4a"])
    func coverReplacesExisting(name: String) throws {
        let url = try tempCopy(of: name)
        let a = try #require(Data(base64Encoded: pngBase64))
        let b = a + Data([0, 0, 0, 0])
        try AudioFile(url: url).write(TrackTags(cover: a), fields: [.cover])
        try AudioFile(url: url).write(TrackTags(cover: b), fields: [.cover])
        #expect(try AudioFile(url: url).readTags().cover == b)
        let h = try #require(ctl_open(url.path))
        defer { ctl_close(h) }
        #expect(ctl_picture_count(h, "Front Cover") == 1)
    }

    @Test func getCoverPrefersFrontCover() throws {
        let url = try tempCopy(of: "silence.flac")
        let png = try #require(Data(base64Encoded: pngBase64))
        let other = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
        let h = try #require(ctl_open(url.path))
        other.withUnsafeBytes { ctl_add_picture(h, $0.bindMemory(to: UInt8.self).baseAddress, other.count, "image/jpeg", "Back Cover") }
        png.withUnsafeBytes { ctl_add_picture(h, $0.bindMemory(to: UInt8.self).baseAddress, png.count, "image/png", "Front Cover") }
        #expect(ctl_save(h))
        ctl_close(h)
        #expect(try AudioFile(url: url).readTags().cover == png)
    }

    @Test(arguments: ["silence.mp3", "silence.flac"])
    func untypedPictureIsNotFrontCoverOutsideMP4(name: String) throws {
        let url = try tempCopy(of: name)
        let png = try #require(Data(base64Encoded: pngBase64))
        let h = try #require(ctl_open(url.path))
        png.withUnsafeBytes { ctl_add_picture(h, $0.bindMemory(to: UInt8.self).baseAddress, png.count, "image/png", "") }
        #expect(ctl_save(h))
        ctl_close(h)
        let h2 = try #require(ctl_open(url.path))
        #expect(ctl_picture_count(h2, "Front Cover") == 0)
        ctl_close(h2)
        #expect(try AudioFile(url: url).frontCover() == nil)
    }

    @Test(arguments: ["silence.mp3", "silence.flac"])
    func frontCoverIgnoresOtherPictures(name: String) throws {
        let url = try tempCopy(of: name)
        let png = try #require(Data(base64Encoded: pngBase64))
        let h = try #require(ctl_open(url.path))
        png.withUnsafeBytes { ctl_add_picture(h, $0.bindMemory(to: UInt8.self).baseAddress, png.count, "image/png", "Back Cover") }
        #expect(ctl_save(h))
        ctl_close(h)
        #expect(try AudioFile(url: url).readTags().cover == png)   // fallback: first picture
        #expect(try AudioFile(url: url).frontCover() == nil)
        let front = png + Data([1, 2])
        try AudioFile(url: url).write(TrackTags(cover: front), fields: [.cover])
        #expect(try AudioFile(url: url).frontCover() == front)
    }

    @Test func frontCoverReadsUntypedMP4Picture() throws {
        let url = try tempCopy(of: "silence.m4a")
        let png = try #require(Data(base64Encoded: pngBase64))
        try AudioFile(url: url).write(TrackTags(cover: png), fields: [.cover])
        #expect(try AudioFile(url: url).frontCover() == png)
    }

    @Test(arguments: fixtureNames())
    func listValuesRoundTrip(name: String) throws {
        let url = try tempCopy(of: name)
        try AudioFile(url: url).write(lists: [.artist: ["A", "B"], .genre: ["House"], .title: []], cover: nil,
                                      fields: [.artist, .genre, .title])
        let file = try AudioFile(url: url)
        #expect(try file.readValues(.artist) == ["A", "B"], "\(name)")
        #expect(try file.readValues(.genre) == ["House"])
        #expect(try file.readValues(.title) == [])
        #expect(try file.readTags().artist == "A")   // single-value API: first value
        try AudioFile(url: url).write(lists: [.artist: []], cover: nil, fields: [.artist])
        #expect(try AudioFile(url: url).readValues(.artist) == [])
        #expect(try AudioFile(url: url).readValues(.genre) == ["House"])
    }

    @Test(arguments: fixtureNames())
    func untouchedFieldsSurvive(name: String) throws {
        let url = try tempCopy(of: name)
        try AudioFile(url: url).write(TrackTags(title: "Old", album: "Keep"), fields: [.title, .album])
        try AudioFile(url: url).write(TrackTags(title: "New"), fields: [.title])
        let back = try AudioFile(url: url).readTags()
        #expect(back.title == "New")
        #expect(back.album == "Keep")
    }

    @Test func readOnlyFileThrows() throws {
        let url = try tempCopy(of: "silence.mp3")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        #expect(throws: AudioFileError.self) {
            try AudioFile(url: url).write(TrackTags(title: "X"), fields: [.title])
        }
    }

    private func leftovers(_ url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            .filter { $0 != url.lastPathComponent }
    }

    @Test(arguments: fixtureNames())
    func writeLeavesNoTempAndKeepsPermissions(name: String) throws {
        let url = try tempCopy(of: name)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
        try AudioFile(url: url).write(TrackTags(title: "T"), fields: [.title])
        #expect(try leftovers(url).isEmpty)
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(perms == 0o640)
    }

    @Test func readOnlyFailureLeavesNoTempAndFileUnchanged() throws {
        let url = try tempCopy(of: "silence.mp3")
        let before = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        #expect(throws: AudioFileError.self) {
            try AudioFile(url: url).write(TrackTags(title: "X"), fields: [.title])
        }
        #expect(try leftovers(url).isEmpty)
        #expect(try Data(contentsOf: url) == before)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o444)
    }

    @Test(arguments: ["garbage.mp3", "garbage.flac", "garbage.wav", "garbage.m4a"])
    func garbageFilesCannotOpen(name: String) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data((0..<4096).map { _ in UInt8.random(in: 0...255) }).write(to: url)
        #expect(throws: AudioFileError.self) { try AudioFile(url: url) }
    }

    @Test func writeThroughSymlinkReplacesTargetKeepsLink() throws {
        let real = try tempCopy(of: "silence.mp3")
        let link = real.deletingLastPathComponent().appendingPathComponent("link.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try AudioFile(url: link).write(TrackTags(title: "Via Link"), fields: [.title])
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil)
        #expect(try AudioFile(url: real).readTags().title == "Via Link")
        #expect(try FileManager.default.contentsOfDirectory(atPath: real.deletingLastPathComponent().path).count == 2)
    }
}
