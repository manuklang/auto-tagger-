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
        #expect(terminal(events, url)?.status == .proposed(.deezer))
        #expect(terminal(events, url)?.proposal?.found.genre == "Deezer House")
        #expect(terminal(events, url)?.proposal?.fields.contains(.genre) == true)
        #expect(terminal(events, url)?.proposal?.platform == .deezer)
    }

    @Test func failingPlatformFallsThrough() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in throw HTTPError.status(429) }
        let a2 = StubSource(id: .beatsource) { _ in throw PlatformError.unexpectedFormat("blocked") }
        let b = StubSource(id: .deezer) { _ in [candidate(.deezer, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [a, a2, b], options: options([.beatport, .beatsource, .deezer]), coverLoader: noCover)
        let events = await collect(engine, [url])
        let t = try #require(terminal(events, url))
        #expect(t.status == .proposed(.deezer))
        #expect(t.platformErrors[.beatport] == "HTTP 429")
        #expect(t.platformErrors[.beatsource] == "blocked")
        #expect(t.proposal?.found.genre == "House")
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
        for f in files { #expect(terminal(events, f)?.status == .proposed(.deezer)) }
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
        let t = terminal(await collect(engine, [url]), url)
        #expect(t?.status == .notFound)
        #expect(t?.proposal == nil)
    }

    @Test func readOnlyFileStillGetsProposal() async throws {
        let ro = try taggedFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: ro.path)
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], concurrency: 1), coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [ro]), ro))
        #expect(t.status == .proposed(.beatport))
        #expect(t.proposal?.fields == [.genre])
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
        #expect(terminal(events, good)?.status == .proposed(.beatport))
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
        let events = await collect(engine, [url])
        let p = try #require(terminal(events, url)?.proposal)
        #expect(p.fields == [.key])   // existing genre kept, empty key filled
        #expect(p.found.genre == "Tech House")   // `found` is what the platform returned
        #expect(p.found.key == "A min")
    }

    @Test func missingFoundFieldsDoNotEraseExisting() async throws {
        let url = try taggedFile(extra: TrackTags(genre: "House", key: "C"))
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "Techno"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport]), coverLoader: noCover)
        let p = try #require(terminal(await collect(engine, [url]), url)?.proposal)
        #expect(p.found.genre == "Techno")
        #expect(p.found.key == nil)
        #expect(p.fields == [.genre])
    }

    @Test func malformedTrackNumberAndBpmNeverOverwriteExisting() async throws {
        let url = try taggedFile(extra: TrackTags(bpm: "120", trackNumber: "5"))
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House", bpm: "n/a", trackNumber: "A1"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre, .bpm, .trackNumber]),
                                   coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .proposed(.beatport))
        let p = try #require(t.proposal)
        #expect(p.fields == [.genre])
        #expect(p.found.bpm == nil)          // sanitized away, never proposed
        #expect(p.found.trackNumber == nil)
    }

    @Test func wellFormedTrackNumberAndBpmAreWritten() async throws {
        let url = try taggedFile(extra: TrackTags(bpm: "120", trackNumber: "5"))
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(bpm: "124.5", trackNumber: "3/12"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.bpm, .trackNumber]),
                                   coverLoader: noCover)
        let p = try #require(terminal(await collect(engine, [url]), url)?.proposal)
        #expect(p.found.bpm == "124.5")
        #expect(p.found.trackNumber == "3/12")
        #expect(p.fields == [.bpm, .trackNumber])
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
        #expect(t1?.status == .proposed(.beatport))
        #expect(t1?.proposal == nil)

        let without = try taggedFile()
        let p2 = terminal(await collect(engine, [without]), without)?.proposal
        #expect(p2?.fields == [.cover])
        #expect(p2?.found.cover == small)

        let withSmaller = try taggedFile()
        try AudioFile(url: withSmaller).write(TrackTags(cover: small), fields: [.cover])
        let bigEngine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.cover]), coverLoader: { _ in big })
        let p3 = terminal(await collect(bigEngine, [withSmaller]), withSmaller)?.proposal
        #expect(p3?.fields == [.cover])
        #expect(p3?.found.cover == big)
    }

    @Test func identicalPlatformCoverIsFlaggedAsAlreadyCurrent() async throws {
        let cover = try png(side: 600)
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, coverURL: URL(string: "https://example.com/c.png"))]
        }
        let url = try taggedFile()
        try AudioFile(url: url).write(TrackTags(cover: cover), fields: [.cover])
        var opts = options([.beatport], fields: [.cover])
        opts.ignoreCoverSizeRule = true
        let engine = TaggingEngine(sources: [a], options: opts, coverLoader: { _ in cover })
        let event = terminal(await collect(engine, [url]), url)
        #expect(event?.proposal == nil)
        #expect(event?.coverAlreadyCurrent == true)
    }

    @Test func nonJPEGPNGPlatformCoverIsNotProposed() async throws {
        let ctx = try #require(CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let img = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))
        let tiff = out as Data
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House"), coverURL: URL(string: "https://example.com/c.tif"))]
        }
        let url = try taggedFile()
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.cover, .genre]),
                                   coverLoader: { _ in tiff })
        let event = terminal(await collect(engine, [url]), url)
        #expect(event?.proposal?.fields == [.genre])
        #expect(event?.proposal?.found.cover == nil)
        #expect(event?.platformErrors[.beatport] == "cover: kein JPEG/PNG")
    }

    @Test func ignoreCoverSizeRuleProposesSmallerCover() async throws {
        let big = try png(side: 1000), small = try png(side: 500)
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, coverURL: URL(string: "https://example.com/c.png"))]
        }
        let url = try taggedFile()
        try AudioFile(url: url).write(TrackTags(cover: big), fields: [.cover])
        var opts = options([.beatport], fields: [.cover])
        opts.ignoreCoverSizeRule = true
        let engine = TaggingEngine(sources: [a], options: opts, coverLoader: { _ in small })
        let p = try #require(terminal(await collect(engine, [url]), url)?.proposal)
        #expect(p.fields.contains(.cover))
        #expect(p.found.cover == small)
        // onlyFillEmpty still blocks replacing an existing cover.
        opts.onlyFillEmpty = true
        let blocked = TaggingEngine(sources: [a], options: opts, coverLoader: { _ in small })
        #expect(terminal(await collect(blocked, [url]), url)?.proposal == nil)
    }

    @Test func noChangesYieldsNilProposal() async throws {
        let url = try taggedFile(extra: TrackTags(genre: "House"))
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(genre: "House"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre]), coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .proposed(.beatport))
        #expect(t.proposal == nil)
    }

    @Test func engineNeverWrites() async throws {
        let names = ["silence.wav", "silence.aiff", "silence.flac", "silence.m4a", "silence.mp3"]
        let files = try names.map { try tempCopy(of: $0) }
        for f in files { try AudioFile(url: f).write(TrackTags(title: "Test Track", artist: "Test Artist"), fields: [.title, .artist]) }
        let before = try files.map { try Data(contentsOf: $0) }
        let img = try png(side: 10)
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House", key: "A min"),
                       coverURL: URL(string: "https://example.com/c.png"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre, .key, .cover]),
                                   coverLoader: { _ in img })
        let events = await collect(engine, files)
        for f in files {
            let t = try #require(terminal(events, f))
            #expect(t.status == .proposed(.beatport), "\(f.lastPathComponent)")
            #expect(t.proposal != nil)
        }
        #expect(try files.map { try Data(contentsOf: $0) } == before)
    }

    @Test func coverFailureStillWritesOtherFields() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in
            [candidate(.beatport, tags: TrackTags(genre: "House"), coverURL: URL(string: "https://example.com/c.png"))]
        }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], fields: [.genre, .cover]), coverLoader: noCover)
        let t = try #require(terminal(await collect(engine, [url]), url))
        #expect(t.status == .proposed(.beatport))
        #expect(t.platformErrors[.beatport]?.hasPrefix("cover:") == true)
        let p = try #require(t.proposal)
        #expect(p.found.genre == "House")
        #expect(p.found.cover == nil)
        #expect(p.fields == [.genre])
    }

    @Test func camelotKeyWritten() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(key: "A min"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], keyFormat: .camelot), coverLoader: noCover)
        #expect(terminal(await collect(engine, [url]), url)?.proposal?.found.key == "8A")
    }

    @Test func unparsableKeyWrittenAsOriginalInCamelotMode() async throws {
        let url = try taggedFile()
        let a = StubSource(id: .beatport) { _ in [candidate(.beatport, tags: TrackTags(key: "Open Key 5m"))] }
        let engine = TaggingEngine(sources: [a], options: options([.beatport], keyFormat: .camelot), coverLoader: noCover)
        #expect(terminal(await collect(engine, [url]), url)?.proposal?.found.key == "Open Key 5m")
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
            if case .proposed = e.status { tagged += 1; break }
        }
        // Far longer than the full batch (20 files x 150 ms / 2) would take.
        try await Task.sleep(for: .seconds(2))
        #expect(await counter.value <= opts.concurrency + 2)
        for f in files {
            let t = try AudioFile(url: f).readTags()
            #expect(t.genre == nil && t.key == nil)   // the engine never writes
            #expect(t.title == "Test Track")
        }
        #expect(tagged == 1)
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
            for await e in engine.run(files: files) { if case .proposed = e.status { n += 1 } }
            return n
        }
        while await counter.value < 3 { try await Task.sleep(for: .milliseconds(10)) }
        consumer.cancel()
        _ = await consumer.value
        try await Task.sleep(for: .seconds(2))
        #expect(await counter.value <= 5)
        let untouched = try files.allSatisfy { try AudioFile(url: $0).readTags().genre == nil }
        #expect(untouched)
    }

    @Test func cancelBetweenFetchAndProposalEmitsNothing() async throws {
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
        let events = await consumer.value
        await gate.open()                     // the download "finishes" after cancellation
        try await Task.sleep(for: .milliseconds(500))
        #expect(events.allSatisfy { $0.proposal == nil })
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
        #expect(t.status == .proposed(.beatport))
        #expect(t.platformErrors[.beatport]?.hasPrefix("cover:") == true)
        let p = try #require(t.proposal)
        #expect(p.found.cover == nil)
        #expect(p.fields == [.genre])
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

@Suite struct TrackTagsSubscriptTests {
    @Test func textSubscriptRoundTripsEveryTextField() {
        var t = TrackTags()
        for f in TagField.allCases where f != .cover { t[text: f] = f.rawValue }
        for f in TagField.allCases where f != .cover { #expect(t[text: f] == f.rawValue) }
        t[text: .genre] = nil
        #expect(t.genre == nil)
        #expect(t[text: .cover] == nil)
    }

    @Test func optionsCoverRuleFlagIsNotPersisted() throws {
        var o = SettingsStore.defaultOptions
        o.ignoreCoverSizeRule = true
        let json = String(decoding: try JSONEncoder().encode(o), as: UTF8.self)
        #expect(!json.contains("ignoreCoverSizeRule"))
        let back = try JSONDecoder().decode(TaggingOptions.self, from: Data(json.utf8))
        #expect(back.ignoreCoverSizeRule == false)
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
