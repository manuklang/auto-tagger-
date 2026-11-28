import CTagLib
import Foundation
import Testing
@testable import TaggerCore

private let pngA = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
private let pngB = pngA + Data([0, 0, 0, 0])

private let formats = ["silence.wav", "silence.aiff", "silence.flac", "silence.m4a", "silence.mp3"]

private func copyFixture(_ name: String) throws -> URL {
    let src = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let dst = dir.appendingPathComponent(name)
    try FileManager.default.copyItem(at: src, to: dst)
    return dst
}

private func read(_ url: URL) throws -> TrackTags { try AudioFile(url: url).readTags() }
private func front(_ url: URL) throws -> Data? { try AudioFile(url: url).frontCover() }

private let textFields = Set(TagField.allCases.filter { $0 != .cover })

private let fullTags = TrackTags(
    title: "Losing It (Extended Mix)", artist: "Fisher & Friend", album: "Album Ü", albumArtist: "Fisher",
    remixer: "Some Remixer", label: "Catch & Release", genre: "Tech House", style: "Minimal", bpm: "124",
    key: "A min", releaseDate: "2024-05-17", catalogNumber: "CAR001", isrc: "GBABC2400001",
    trackNumber: "3/12", publisher: "Publisher Ltd", url: "https://example.com/t/1", cover: pngA)

@Suite struct TagWriterTests {
    @Test(arguments: formats)
    func saveVerifiesAllFields(name: String) async throws {
        let url = try copyFixture(name)
        let writer = TagWriter()
        let results = await writer.save([FileChange(file: url, values: fullTags, fields: Set(TagField.allCases))])
        #expect(results == [SaveResult(file: url, status: .saved)])
        let back = try read(url)
        for field in textFields {
            #expect(VerifyRules.equal(field, written: fullTags[text: field], readBack: back[text: field]), "\(field)")
        }
        #expect(try front(url) == pngA)
        #expect(await writer.canUndo)
    }

    @Test(arguments: formats)
    func verifyFailureDetected(name: String) async throws {
        let url = try copyFixture(name)
        let writer = TagWriter(readBack: { url in
            var t = try AudioFile(url: url).readTags()
            t.cover = try AudioFile(url: url).frontCover()
            if t.genre != nil { t.genre = "Tampered" }
            return t
        })
        let change = FileChange(file: url, values: TrackTags(title: "T", genre: "House"), fields: [.title, .genre])
        #expect(await writer.save([change]) == [SaveResult(file: url, status: .verifyFailed([.genre]))])
    }

    @Test func verifyFailedListsEveryMismatchInFieldOrder() async throws {
        let url = try copyFixture("silence.flac")
        let writer = TagWriter(readBack: { _ in TrackTags(title: "x", genre: "x", bpm: "1", cover: pngB) })
        let change = FileChange(file: url, values: TrackTags(title: "T", genre: "G", bpm: "124", cover: pngA),
                                fields: [.cover, .bpm, .genre, .title])
        #expect(await writer.save([change]) ==
                [SaveResult(file: url, status: .verifyFailed([.title, .genre, .bpm, .cover]))])
    }

    @Test func readBackErrorAfterWriteIsVerifyFailureAndUndoable() async throws {
        let url = try copyFixture("silence.mp3")
        let writer = TagWriter(readBack: { _ in throw AudioFileError.cannotOpen(URL(fileURLWithPath: "/")) })
        let results = await writer.save([FileChange(file: url, values: TrackTags(title: "T", genre: "G"),
                                                    fields: [.genre, .title])])
        #expect(results == [SaveResult(file: url, status: .verifyFailed([.title, .genre]))])
        #expect(try read(url).title == "T")
        #expect(await writer.canUndo)
    }

    @Test(arguments: formats)
    func undoRestoresExactly(name: String) async throws {
        let url = try copyFixture(name)
        try AudioFile(url: url).write(TrackTags(title: "Old", album: "Keep", cover: pngA), fields: [.title, .album, .cover])
        let writer = TagWriter()
        let change = FileChange(file: url, values: TrackTags(title: "New", genre: "House", cover: pngB),
                                fields: [.title, .genre, .cover])
        #expect(await writer.save([change]) == [SaveResult(file: url, status: .saved)])
        var back = try read(url)
        #expect(back.title == "New" && back.genre == "House" && back.album == "Keep")
        #expect(try front(url) == pngB)

        #expect(await writer.undoLast() == [SaveResult(file: url, status: .saved)])
        back = try read(url)
        #expect(back.title == "Old")
        #expect(back.genre == nil)
        #expect(back.album == "Keep")
        #expect(try front(url) == pngA)
    }

    @Test(arguments: ["silence.mp3", "silence.flac"])
    func undoRemovesAddedFrontCoverAndKeepsBackCover(name: String) async throws {
        let url = try copyFixture(name)
        let h = try #require(ctl_open(url.path))
        pngB.withUnsafeBytes { ctl_add_picture(h, $0.bindMemory(to: UInt8.self).baseAddress, pngB.count, "image/png", "Back Cover") }
        #expect(ctl_save(h))
        ctl_close(h)
        let writer = TagWriter()
        let results = await writer.save([FileChange(file: url, values: TrackTags(cover: pngA), fields: [.cover])])
        #expect(results == [SaveResult(file: url, status: .saved)])
        #expect(await writer.undoLast() == [SaveResult(file: url, status: .saved)])
        #expect(try front(url) == nil)
        let h2 = try #require(ctl_open(url.path))
        defer { ctl_close(h2) }
        #expect(ctl_picture_count(h2, "Back Cover") == 1)
        #expect(ctl_picture_count(h2, "Front Cover") == 0)
    }

    @Test func undoClearedAfterUndo() async throws {
        let url = try copyFixture("silence.mp3")
        let writer = TagWriter()
        #expect(await writer.canUndo == false)
        _ = await writer.save([FileChange(file: url, values: TrackTags(title: "T"), fields: [.title])])
        #expect(await writer.canUndo)
        #expect(await writer.undoLast().count == 1)
        #expect(await writer.canUndo == false)
        #expect(await writer.undoLast() == [])
    }

    @Test func undoOnNothingIsEmpty() async {
        #expect(await TagWriter().undoLast() == [])
    }

    @Test func newSaveReplacesUndo() async throws {
        let a = try copyFixture("silence.mp3")
        let b = try copyFixture("silence.flac")
        try AudioFile(url: a).write(TrackTags(title: "A0"), fields: [.title])
        try AudioFile(url: b).write(TrackTags(title: "B0"), fields: [.title])
        let writer = TagWriter()
        _ = await writer.save([FileChange(file: a, values: TrackTags(title: "A1"), fields: [.title])])
        _ = await writer.save([FileChange(file: b, values: TrackTags(title: "B1"), fields: [.title])])
        #expect(await writer.undoLast() == [SaveResult(file: b, status: .saved)])
        #expect(try read(a).title == "A1")
        #expect(try read(b).title == "B0")
    }

    @Test func snapshotTakenAtSaveTime() async throws {
        let url = try copyFixture("silence.m4a")
        try AudioFile(url: url).write(TrackTags(title: "Proposal time"), fields: [.title])
        let change = FileChange(file: url, values: TrackTags(title: "New"), fields: [.title])
        // Edited in another app after the proposal was built, before saving.
        try AudioFile(url: url).write(TrackTags(title: "Edited elsewhere"), fields: [.title])
        let writer = TagWriter()
        _ = await writer.save([change])
        _ = await writer.undoLast()
        #expect(try read(url).title == "Edited elsewhere")
    }

    @Test func readOnlyFileFails() async throws {
        let locked = try copyFixture("silence.mp3")
        let ok = try copyFixture("silence.flac")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: locked.path)
        let before = try Data(contentsOf: locked)
        let writer = TagWriter()
        let results = await writer.save([
            FileChange(file: locked, values: TrackTags(title: "X"), fields: [.title]),
            FileChange(file: ok, values: TrackTags(title: "Y"), fields: [.title]),
        ])
        #expect(results.count == 2)
        #expect(results[0].file == locked)
        guard case .failed(let message) = results[0].status else {
            Issue.record("expected .failed, got \(results[0].status)"); return
        }
        #expect(!message.isEmpty)
        #expect(results[1] == SaveResult(file: ok, status: .saved))
        #expect(try Data(contentsOf: locked) == before)
        #expect(try read(ok).title == "Y")
        // The failed file is not part of the undo snapshot.
        #expect(await writer.undoLast() == [SaveResult(file: ok, status: .saved)])
    }

    @Test func failedUndoStaysUndoableAndRetriesOnlyThatFile() async throws {
        let a = try copyFixture("silence.mp3")
        let b = try copyFixture("silence.flac")
        try AudioFile(url: a).write(TrackTags(title: "OldA"), fields: [.title])
        try AudioFile(url: b).write(TrackTags(title: "OldB"), fields: [.title])
        let writer = TagWriter()
        let saved = await writer.save([
            FileChange(file: a, values: TrackTags(title: "NewA"), fields: [.title]),
            FileChange(file: b, values: TrackTags(title: "NewB"), fields: [.title]),
        ])
        #expect(saved.map(\.status) == [.saved, .saved])
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: a.path)

        let first = await writer.undoLast()
        #expect(first.count == 2)
        #expect(first[0].file == a)
        guard case .failed = first[0].status else { Issue.record("expected .failed, got \(first[0].status)"); return }
        #expect(first[1] == SaveResult(file: b, status: .saved))
        #expect(await writer.canUndo)
        #expect(try read(b).title == "OldB")

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: a.path)
        #expect(await writer.undoLast() == [SaveResult(file: a, status: .saved)])
        #expect(await writer.canUndo == false)
        #expect(try read(a).title == "OldA")
    }

    @Test func missingFileFails() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp3")
        let writer = TagWriter()
        let results = await writer.save([FileChange(file: url, values: TrackTags(title: "X"), fields: [.title])])
        guard case .failed = results.first?.status else { Issue.record("expected .failed"); return }
        #expect(await writer.canUndo == false)
    }

    @Test func emptySaveDoesNotTouchFilesOrUndo() async throws {
        let url = try copyFixture("silence.mp3")
        try AudioFile(url: url).write(TrackTags(title: "Old"), fields: [.title])
        let writer = TagWriter()
        #expect(await writer.save([]) == [])
        #expect(await writer.canUndo == false)
        _ = await writer.save([FileChange(file: url, values: TrackTags(title: "New"), fields: [.title])])
        let bytes = try Data(contentsOf: url)
        let noop = FileChange(file: url, values: TrackTags(title: "Ignored"), fields: [])
        #expect(await writer.save([noop]) == [SaveResult(file: url, status: .saved)])
        #expect(try Data(contentsOf: url) == bytes)
        #expect(await writer.canUndo)
        _ = await writer.undoLast()
        #expect(try read(url).title == "Old")
    }

    @Test func valuesAreTrimmedAndBlankMeansRemove() async throws {
        let url = try copyFixture("silence.flac")
        try AudioFile(url: url).write(TrackTags(genre: "Old Genre"), fields: [.genre])
        let writer = TagWriter()
        let change = FileChange(file: url, values: TrackTags(title: "  Padded \n", genre: "   "), fields: [.title, .genre])
        #expect(await writer.save([change]) == [SaveResult(file: url, status: .saved)])
        let back = try read(url)
        #expect(back.title == "Padded")
        #expect(back.genre == nil)
        _ = await writer.undoLast()
        #expect(try read(url).genre == "Old Genre")
        #expect(try read(url).title == nil)
    }

    @Test func sameFileTwiceInOneBatchUndoesToOriginal() async throws {
        let url = try copyFixture("silence.mp3")
        try AudioFile(url: url).write(TrackTags(title: "Original"), fields: [.title])
        let writer = TagWriter()
        let results = await writer.save([
            FileChange(file: url, values: TrackTags(title: "First"), fields: [.title]),
            FileChange(file: url, values: TrackTags(title: "Second"), fields: [.title]),
        ])
        #expect(results.map(\.status) == [.saved, .saved])
        #expect(try read(url).title == "Second")
        #expect(await writer.undoLast().map(\.status) == [.saved, .saved])
        #expect(try read(url).title == "Original")
    }

    @Test func verifyFailedFileIsUndoable() async throws {
        let url = try copyFixture("silence.wav")
        try AudioFile(url: url).write(TrackTags(title: "Old"), fields: [.title])
        let writer = TagWriter(readBack: { url in
            var t = try AudioFile(url: url).readTags()
            if t.genre != nil { t.genre = "Tampered" }
            return t
        })
        let change = FileChange(file: url, values: TrackTags(title: "New", genre: "House"), fields: [.title, .genre])
        #expect(await writer.save([change]) == [SaveResult(file: url, status: .verifyFailed([.genre]))])
        #expect(await writer.undoLast() == [SaveResult(file: url, status: .saved)])
        let back = try read(url)
        #expect(back.title == "Old" && back.genre == nil)
    }

    /// M4A stores BPM as an integer atom: TagWriter rounds half up before writing to MP4 files.
    @Test(arguments: [("124.5", "125"), ("124.4", "124"), ("124.00", "124"), ("123.97", "124")])
    func bpmIsRoundedForMP4(written: String, expected: String) async throws {
        let url = try copyFixture("silence.m4a")
        let change = FileChange(file: url, values: TrackTags(bpm: written), fields: [.bpm])
        #expect(await TagWriter().save([change]) == [SaveResult(file: url, status: .saved)])
        #expect(try read(url).bpm == expected)
    }

    @Test(arguments: ["silence.flac", "silence.mp3", "silence.wav", "silence.aiff"])
    func bpmKeptAsIsOutsideMP4(name: String) async throws {
        let url = try copyFixture(name)
        let change = FileChange(file: url, values: TrackTags(bpm: "124.5"), fields: [.bpm])
        #expect(await TagWriter().save([change]) == [SaveResult(file: url, status: .saved)])
        #expect(try read(url).bpm == "124.5")
    }

    @Test(arguments: formats)
    func undoRestoresMultiValuedFields(name: String) async throws {
        let url = try copyFixture(name)
        try AudioFile(url: url).write(lists: [.artist: ["A", "B"], .genre: ["House"]], cover: nil, fields: [.artist, .genre])
        let writer = TagWriter()
        let change = FileChange(file: url, values: TrackTags(title: "T", artist: "C", genre: "Techno"),
                                fields: [.title, .artist, .genre])
        #expect(await writer.save([change]) == [SaveResult(file: url, status: .saved)])
        #expect(try AudioFile(url: url).readValues(.artist) == ["C"])   // save is single-value by design
        #expect(await writer.undoLast() == [SaveResult(file: url, status: .saved)])
        let file = try AudioFile(url: url)
        #expect(try file.readValues(.artist) == ["A", "B"], "\(name)")
        #expect(try file.readValues(.genre) == ["House"])
        #expect(try file.readValues(.title) == [])
    }

    @Test func undoVerifyComparesWholeLists() async throws {
        let url = try copyFixture("silence.flac")
        try AudioFile(url: url).write(lists: [.artist: ["A", "B"]], cover: nil, fields: [.artist])
        let writer = TagWriter(readValues: { url, field in
            let values = try AudioFile(url: url).readValues(field)
            return field == .artist && values.count > 1 ? Array(values.prefix(1)) : values
        })
        _ = await writer.save([FileChange(file: url, values: TrackTags(artist: "C"), fields: [.artist])])
        #expect(await writer.undoLast() == [SaveResult(file: url, status: .verifyFailed([.artist]))])
    }

    @Test(arguments: formats)
    func numericAndDateFormsVerify(name: String) async throws {
        let url = try copyFixture(name)
        let change = FileChange(file: url, values: TrackTags(bpm: "124.00", releaseDate: "2024-05-17T10:00:00",
                                                             trackNumber: "03/12"),
                                fields: [.bpm, .releaseDate, .trackNumber])
        #expect(await TagWriter().save([change]) == [SaveResult(file: url, status: .saved)])
    }
}

@Suite struct VerifyRulesTests {
    @Test func nilEqualsEmptyAndWhitespace() {
        #expect(VerifyRules.equal(.title, written: nil, readBack: nil))
        #expect(VerifyRules.equal(.title, written: nil, readBack: ""))
        #expect(VerifyRules.equal(.title, written: "  ", readBack: nil))
        #expect(!VerifyRules.equal(.title, written: nil, readBack: "x"))
        #expect(!VerifyRules.equal(.title, written: "x", readBack: nil))
    }

    @Test func textIsTrimmedThenExact() {
        #expect(VerifyRules.equal(.title, written: " Losing It ", readBack: "Losing It"))
        #expect(!VerifyRules.equal(.title, written: "Losing It", readBack: "losing it"))
        #expect(!VerifyRules.equal(.genre, written: "Tech House", readBack: "TechHouse"))
        #expect(!VerifyRules.equal(.key, written: "A min", readBack: "Am"))
    }

    @Test func bpmComparesNumericallyWithTolerance() {
        #expect(VerifyRules.equal(.bpm, written: "124.00", readBack: "124"))
        #expect(VerifyRules.equal(.bpm, written: "0124", readBack: "124"))
        #expect(VerifyRules.equal(.bpm, written: "124.005", readBack: "124"))
        #expect(!VerifyRules.equal(.bpm, written: "124.5", readBack: "124"))
        #expect(!VerifyRules.equal(.bpm, written: "124", readBack: "125"))
        #expect(!VerifyRules.equal(.bpm, written: "abc", readBack: "124"))
        #expect(VerifyRules.equal(.bpm, written: "abc", readBack: "abc"))
    }

    @Test func trackNumberComparesNumerically() {
        #expect(VerifyRules.equal(.trackNumber, written: "3/12", readBack: "3/12"))
        #expect(VerifyRules.equal(.trackNumber, written: "03", readBack: "3"))
        #expect(VerifyRules.equal(.trackNumber, written: "03/12", readBack: "3/12"))
        #expect(!VerifyRules.equal(.trackNumber, written: "3/12", readBack: "3"))
        #expect(!VerifyRules.equal(.trackNumber, written: "3", readBack: "3/12"))
        #expect(!VerifyRules.equal(.trackNumber, written: "3/12", readBack: "4/12"))
        #expect(!VerifyRules.equal(.trackNumber, written: "3/12", readBack: "3/13"))
        #expect(!VerifyRules.equal(.trackNumber, written: "A1", readBack: "1"))
    }

    @Test func releaseDateAcceptsTagLibForms() {
        #expect(VerifyRules.equal(.releaseDate, written: "2024-05-17", readBack: "2024-05-17"))
        #expect(VerifyRules.equal(.releaseDate, written: "2024", readBack: "2024"))
        // ID3v2 (MP3/WAV/AIFF) reads an ISO timestamp back with a space instead of "T".
        #expect(VerifyRules.equal(.releaseDate, written: "2024-05-17T10:00:00", readBack: "2024-05-17 10:00:00"))
        #expect(!VerifyRules.equal(.releaseDate, written: "2024-05-17", readBack: "2024"))
        #expect(!VerifyRules.equal(.releaseDate, written: "2024-05-17", readBack: "2024-05-18"))
    }
}
