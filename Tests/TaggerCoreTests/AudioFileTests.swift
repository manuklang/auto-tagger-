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
