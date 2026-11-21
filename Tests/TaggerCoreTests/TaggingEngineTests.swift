import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TaggerCore

// MARK: - Helpers

private func tempCopy(of name: String = "silence.mp3", as newName: String? = nil) throws -> URL {
    let src = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let dst = dir.appendingPathComponent(newName ?? name)
    try FileManager.default.copyItem(at: src, to: dst)
    return dst
}

/// A tagged file the stub candidates below match exactly.
private func taggedFile(extra: TrackTags = TrackTags()) throws -> URL {
    let url = try tempCopy()
    var t = extra
    t.title = "Test Track"; t.artist = "Test Artist"
    let fields = Set(TagField.allCases.filter { $0.keyPath.map { t[keyPath: $0] != nil } ?? false })
    try AudioFile(url: url).write(t, fields: fields)
    return url
}

private func candidate(_ platform: PlatformID, title: String = "Test Track", tags: TrackTags = TrackTags(),
                       coverURL: URL? = nil) -> TrackCandidate {
    TrackCandidate(platform: platform, id: "1", tags: tags, title: title, mix: nil,
                   artists: ["Test Artist"], duration: nil, coverURL: coverURL, detailURL: nil)
}

private struct StubSource: PlatformSource {
    let id: PlatformID
    let handler: @Sendable (TrackQuery) async throws -> [TrackCandidate]
    func search(_ q: TrackQuery) async throws -> [TrackCandidate] { try await handler(q) }
}

private func options(_ platforms: [PlatformID], fields: Set<TagField> = [.genre, .key], concurrency: Int = 4,
                     onlyFillEmpty: Bool = false, keyFormat: KeyFormat = .original) -> TaggingOptions {
    TaggingOptions(platforms: platforms, fields: fields, onlyFillEmpty: onlyFillEmpty,
                   keyFormat: keyFormat, concurrency: concurrency)
}

private let noCover: @Sendable (URL) async throws -> Data = { _ in throw HTTPError.status(404) }

private func collect(_ engine: TaggingEngine, _ files: [URL]) async -> [TaggingEvent] {
    var events: [TaggingEvent] = []
    for await e in engine.run(files: files) { events.append(e) }
    return events
}

private func terminal(_ events: [TaggingEvent], _ file: URL) -> TaggingEvent? {
    events.last { $0.file == file && $0.status != .running }
}

private func png(side: Int) throws -> Data {
    let ctx = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let image = try #require(ctx.makeImage())
    let data = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    #expect(CGImageDestinationFinalize(dest))
    return data as Data
}

// MARK: - Tests

@Suite struct TaggingEngineTests {
    @Test func firstMatchingPlatformWins() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in [] }
        let b = StubSource(id: .deezer) { _ in [candidate(.deezer, tags: TrackTags(genre: "Deezer House"))] }
        let c = StubSource(id: .itunes) { _ in [candidate(.itunes, tags: TrackTags(genre: "iTunes House"))] }
        let engine = TaggingEngine(sources: [c, b, a], options: options([.beatport, .deezer, .itunes]), coverLoader: noCover)
        let events = await collect(engine, [url])
        #expect(events.first?.status == .running)
        #expect(terminal(events, url)?.status == .tagged(.deezer))
        #expect(try AudioFile(url: url).readTags().genre == "Deezer House")
    }

    @Test func failingPlatformFallsThrough() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in throw HTTPError.status(429) }
        let a2 = StubSource(id: .beatsource) { _ in throw PlatformError.unexpectedFormat("blocked") }
        let b = StubSource(id: .deezer) { _ in [candidate(.deezer, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [a, a2, b], options: options([.beatport, .beatsource, .deezer]), coverLoader: noCover)
        let events = await collect(engine, [url])
        let t = try #require(terminal(events, url))
        #expect(t.status == .tagged(.deezer))
        #expect(t.platformErrors[.beatport] == "HTTP 429")
        #expect(t.platformErrors[.beatsource] == "blocked")
        #expect(try AudioFile(url: url).readTags().genre == "House")
    }

    @Test func allPlatformsErroringIsFailedNotNotFound() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in throw HTTPError.status(500) }
        let b = StubSource(id: .deezer) { _ in throw HTTPError.transport("offline") }
        let engine = TaggingEngine(sources: [a, b], options: options([.beatport, .deezer]), coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .failed("Alle Plattformen fehlgeschlagen"))
        #expect(t.platformErrors[.beatport] == "HTTP 500")
    }

    @Test func someErrorsWithoutMatchStaysNotFound() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in throw HTTPError.status(500) }
        let b = StubSource(id: .deezer) { _ in [] }
        let engine = TaggingEngine(sources: [a, b], options: options([.beatport, .deezer]), coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .notFound)
        #expect(t.platformErrors[.beatport] == "HTTP 500")
    }

    @Test func blockedPlatformIsSkippedForRestOfRun() async throws {
        let files = try (0..<10).map { _ in try taggedFile() }
        let counter = Counter()
        let blocked = StubSource(id: .beatport) { _ in
            await counter.increment()
            throw PlatformError.unexpectedFormat("blocked")
        }
        let b = StubSource(id: .deezer) { _ in [candidate(.deezer, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [blocked, b], options: options([.beatport, .deezer], concurrency: 1),
                                   coverLoader: noCover)
        let events = await collect(engine, files)
        #expect(await counter.value == 1)
        for f in files { #expect(terminal(events, f)?.status == .tagged(.deezer)) }
        #expect(terminal(events, files[0])?.platformErrors[.beatport] == "blocked")
    }

    @Test func blockedEverywhereAcrossRunIsFailedForLaterFilesToo() async throws {
        let files = try (0..<3).map { _ in try taggedFile() }
        let a = StubSource(id: .beatport) { _ in throw PlatformError.unexpectedFormat("blocked") }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], concurrency: 1), coverLoader: noCover)
        let events = await collect(engine, files)
        for f in files { #expect(terminal(events, f)?.status == .failed("Alle Plattformen fehlgeschlagen")) }
    }

    @Test func noMatchIsNotFound() async throws {
        let url = try taggedFile(extra: TrackTags(genre: "Original"))
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, title: "Completely Different", tags: TrackTags(genre: "X"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport]), coverLoader: noCover)
        #expect(terminal(await collect(engine, [url]), url)?.status == .notFound)
        #expect(try AudioFile(url: url).readTags().genre == "Original")
    }

    @Test func unwritableFileFails() async throws {
        let bad = try taggedFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: bad.path)
        let good = try taggedFile()
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], concurrency: 1), coverLoader: noCover)
        let events = await collect(engine, [bad, good])
        guard case .failed = terminal(events, bad)?.status else { Issue.record("expected failed"); return }
        #expect(terminal(events, good)?.status == .tagged(.beatport))
        #expect(try AudioFile(url: bad).readTags().genre == nil)
    }

    @Test func garbageFileFailsAndRunContinues() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let garbage = dir.appendingPathComponent("garbage.mp3")
        try Data((0..<2048).map { _ in UInt8.random(in: 0...255) }).write(to: garbage)
        let good = try taggedFile()
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], concurrency: 1), coverLoader: noCover)
        let events = await collect(engine, [garbage, good])
        guard case .failed = terminal(events, garbage)?.status else { Issue.record("expected failed"); return }
        #expect(terminal(events, good)?.status == .tagged(.beatport))
    }

    @Test func exactlyOneTerminalEventPerFile() async throws {
        let files = try (0..<5).map { _ in try taggedFile() }
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], concurrency: 3), coverLoader: noCover)
        let events = await collect(engine, files)
        for f in files {
            #expect(events.filter { $0.file == f && $0.status == .running }.count == 1)
            #expect(events.filter { $0.file == f && $0.status != .running }.count == 1)
        }
    }

    @Test func onlyFillEmptyKeepsExisting() async throws {
        let url = try taggedFile(extra: TrackTags(genre: "House"))
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "Tech House", key: "A min"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], onlyFillEmpty: true), coverLoader: noCover)
        _ = await collect(engine, [url])
        let back = try AudioFile(url: url).readTags()
        #expect(back.genre == "House")
        #expect(back.key == "A min")   // empty field is still filled
    }

    @Test func missingFoundFieldsDoNotEraseExisting() async throws {
        let url = try taggedFile(extra: TrackTags(genre: "House", key: "C"))
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "Techno"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport]), coverLoader: noCover)
        _ = await collect(engine, [url])
        let back = try AudioFile(url: url).readTags()
        #expect(back.genre == "Techno")
        #expect(back.key == "C")
    }

    @Test func malformedTrackNumberAndBpmNeverOverwriteExisting() async throws {
        let url = try taggedFile(extra: TrackTags(bpm: "120", trackNumber: "5"))
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House", bpm: "n/a", trackNumber: "A1"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre, .bpm, .trackNumber]),
                                   coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .tagged(.beatport))
        let back = try AudioFile(url: url).readTags()
        #expect(back.genre == "House")
        #expect(back.bpm == "120")
        #expect(back.trackNumber == "5")
    }

    @Test func wellFormedTrackNumberAndBpmAreWritten() async throws {
        let url = try taggedFile(extra: TrackTags(bpm: "120", trackNumber: "5"))
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(bpm: "124.5", trackNumber: "3/12"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.bpm, .trackNumber]),
                                   coverLoader: noCover)
        _ = await collect(engine, [url])
        let back = try AudioFile(url: url).readTags()
        #expect(back.bpm == "124.5")
        #expect(back.trackNumber == "3/12")
    }

    @Test func coverOnlyIfLarger() async throws {
        let big = try png(side: 1000), small = try png(side: 500)
        let coverURL = URL(string: "https://example.com/c.png")!
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, coverURL: coverURL)] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.cover]),
                                   coverLoader: { _ in small })

        let withBig = try taggedFile()
        try AudioFile(url: withBig).write(TrackTags(cover: big), fields: [.cover])
        let t1 = terminal(await collect(engine, [withBig]), withBig)
        #expect(t1?.status == .tagged(.beatport))
        #expect(try AudioFile(url: withBig).coverPixelSize() == 1000)

        let without = try taggedFile()
        _ = await collect(engine, [without])
        #expect(try AudioFile(url: without).coverPixelSize() == 500)

        let withSmaller = try taggedFile()
        try AudioFile(url: withSmaller).write(TrackTags(cover: small), fields: [.cover])
        let bigEngine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.cover]), coverLoader: { _ in big })
        _ = await bigEngine.run(files: [withSmaller]).reduce(into: 0) { n, _ in n += 1 }
        #expect(try AudioFile(url: withSmaller).coverPixelSize() == 1000)
    }

    @Test func coverFailureStillWritesOtherFields() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House"), coverURL: URL(string: "https://example.com/c.png"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre, .cover]), coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .tagged(.beatport))
        #expect(t.platformErrors[.beatport]?.hasPrefix("cover:") == true)
        let back = try AudioFile(url: url).readTags()
        #expect(back.genre == "House")
        #expect(back.cover == nil)
    }

    @Test func camelotKeyWritten() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(key: "A min"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], keyFormat: .camelot), coverLoader: noCover)
        _ = await collect(engine, [url])
        #expect(try AudioFile(url: url).readTags().key == "8A")
    }

    @Test func unparsableKeyWrittenAsOriginalInCamelotMode() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(key: "Open Key 5m"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], keyFormat: .camelot), coverLoader: noCover)
        _ = await collect(engine, [url])
        #expect(try AudioFile(url: url).readTags().key == "Open Key 5m")
    }

    @Test func cancelStopsScheduling() async throws {
        let files = try (0..<20).map { _ in try taggedFile() }
        let counter = Counter()
        let a = StubSource(id: .beatport) { _ in
            await counter.increment()
            try await Task.sleep(for: .milliseconds(150))
            return [candidate(.beatport, tags: TrackTags(genre: "House", key: "A min"))]
        }
        let opts = options([.beatport], concurrency: 2)
        let engine = TaggingEngine(sources: [a], options: opts, coverLoader: noCover)
        var tagged = 0
        for await e in engine.run(files: files) {
            if case .tagged = e.status { tagged += 1; break }
        }
        // Far longer than the full batch (20 files x 150 ms / 2) would take.
        try await Task.sleep(for: .seconds(2))
        #expect(await counter.value <= opts.concurrency + 2)
        var written = 0
        for f in files {
            let t = try AudioFile(url: f).readTags()
            #expect((t.genre != nil) == (t.key != nil))   // never half-written
            #expect(t.title == "Test Track")
            if t.genre != nil { written += 1 }
        }
        #expect(tagged == 1)
        #expect(written >= 1 && written <= opts.concurrency + 2)
    }

    @Test func cancellingConsumerTaskStopsRun() async throws {
        let files = try (0..<20).map { _ in try taggedFile() }
        let counter = Counter()
        let a = StubSource(id: .beatport) { _ in
            await counter.increment()
            try await Task.sleep(for: .milliseconds(150))
            return [candidate(.beatport, tags: TrackTags(genre: "House"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], concurrency: 2), coverLoader: noCover)
        let consumer = Task { () -> Int in
            var n = 0
            for await e in engine.run(files: files) { if case .tagged = e.status { n += 1 } }
            return n
        }
        while await counter.value < 3 { try await Task.sleep(for: .milliseconds(10)) }
        consumer.cancel()
        _ = await consumer.value
        try await Task.sleep(for: .seconds(2))
        #expect(await counter.value <= 5)
        let written = try files.filter { try AudioFile(url: $0).readTags().genre != nil }.count
        #expect(written < 20)
    }

    @Test func cancelBetweenFetchAndWriteLeavesFileUntouched() async throws {
        let url = try taggedFile()
        let gate = Gate()
        let img = try png(side: 10)
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House"), coverURL: URL(string: "https://example.com/c.png"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre, .cover]),
                                   coverLoader: { _ in await gate.enterAndWait(); return img })
        let consumer = Task { () -> [TaggingEvent] in
            var events: [TaggingEvent] = []
            for await e in engine.run(files: [url]) { events.append(e) }
            return events
        }
        while !(await gate.entered) { try await Task.sleep(for: .milliseconds(10)) }
        consumer.cancel()
        _ = await consumer.value
        await gate.open()                     // the download "finishes" after cancellation
        try await Task.sleep(for: .milliseconds(500))
        let back = try AudioFile(url: url).readTags()
        #expect(back.genre == nil)
        #expect(back.cover == nil)
        #expect(back.title == "Test Track")
    }

    @Test func undecodableCoverIsNotEmbedded() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House"), coverURL: URL(string: "https://example.com/c.png"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre, .cover]),
                                   coverLoader: { _ in Data("<html>".utf8) })
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .tagged(.beatport))
        #expect(t.platformErrors[.beatport]?.hasPrefix("cover:") == true)
        let back = try AudioFile(url: url).readTags()
        #expect(back.cover == nil)
        #expect(back.genre == "House")
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

/// Lets a test hold a loader open and release it later (ignores task cancellation on purpose).
private actor Gate {
    private(set) var entered = false
    private var isOpen = false
    private var waiter: CheckedContinuation<Void, Never>?
    func enterAndWait() async {
        entered = true
        if isOpen { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func open() { isOpen = true; waiter?.resume(); waiter = nil }
}

@Suite struct MergeTests {
    @Test func replacesAndSkipsNil() {
        let (t, w) = TaggingEngine.merge(existing: TrackTags(genre: "A", key: "B"), found: TrackTags(genre: "C"),
                                         fields: [.genre, .key], onlyFillEmpty: false,
                                         existingCoverSize: nil, newCoverSize: nil)
        #expect(t.genre == "C"); #expect(t.key == "B"); #expect(w == [.genre])
    }

    @Test func onlyFillEmptyTreatsBlankAsEmpty() {
        let (t, w) = TaggingEngine.merge(existing: TrackTags(genre: "  "), found: TrackTags(genre: "C"),
                                         fields: [.genre], onlyFillEmpty: true, existingCoverSize: nil, newCoverSize: nil)
        #expect(t.genre == "C"); #expect(w == [.genre])
    }

    @Test func unselectedFieldsUntouched() {
        let (_, w) = TaggingEngine.merge(existing: TrackTags(), found: TrackTags(label: "L", genre: "C"),
                                         fields: [.label], onlyFillEmpty: false, existingCoverSize: nil, newCoverSize: nil)
        #expect(w == [.label])
    }

    @Test func coverRules() {
        let d = Data([1, 2, 3])
        func m(existing: Data?, es: Int?, ns: Int?, only: Bool = false) -> Set<TagField> {
            TaggingEngine.merge(existing: TrackTags(cover: existing), found: TrackTags(cover: d), fields: [.cover],
                                onlyFillEmpty: only, existingCoverSize: es, newCoverSize: ns).1
        }
        #expect(m(existing: nil, es: nil, ns: 500) == [.cover])
        #expect(m(existing: nil, es: nil, ns: nil).isEmpty)   // undecodable bytes are never written
        #expect(m(existing: Data([9]), es: 1000, ns: 500).isEmpty)
        #expect(m(existing: Data([9]), es: 500, ns: 500).isEmpty)
        #expect(m(existing: Data([9]), es: 500, ns: 1000) == [.cover])
        #expect(m(existing: Data([9]), es: 500, ns: 1000, only: true).isEmpty)
        #expect(m(existing: Data([9]), es: nil, ns: 1000).isEmpty)
    }
}

@Suite struct FileScannerTests {
    @Test func scansRecursivelySkipsHiddenAndDedupes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sub = root.appendingPathComponent("sub")
        let hiddenDir = root.appendingPathComponent(".hidden")
        for d in [sub, hiddenDir] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        for p in ["b.mp3", "a.FLAC", "notes.txt", "._a.mp3", ".secret.mp3", "sub/c.wav", ".hidden/d.mp3"] {
            try Data([0]).write(to: root.appendingPathComponent(p))
        }
        let found = FileScanner.audioFiles(in: [root, sub, root.appendingPathComponent("b.mp3")])
        #expect(found.map(\.lastPathComponent) == ["a.FLAC", "b.mp3", "c.wav"])
    }
}
