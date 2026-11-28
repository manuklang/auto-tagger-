import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TaggerCore

private let file = URL(fileURLWithPath: "/tmp/x.mp3")

private func png(side: Int, noisy: Bool = false) throws -> Data {
    let ctx = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    if noisy, let p = ctx.data?.assumingMemoryBound(to: UInt8.self) {
        var s: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<(side * side * 4) { s = s &* 6364136223846793005 &+ 1442695040888963407; p[i] = UInt8(truncatingIfNeeded: s >> 33) }
    }
    let img = try #require(ctx.makeImage())
    let out = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, img, nil)
    #expect(CGImageDestinationFinalize(dest))
    return out as Data
}

private func change(original: TrackTags = TrackTags(title: "Old", artist: "A"),
                    found: TrackTags, fields: Set<TagField>) -> PendingChange {
    PendingChange(original: original,
                  proposal: TagProposal(file: file, found: found, fields: fields, platform: .beatport))
}

@Suite struct PendingChangeTests {
    @Test func initFromProposal() {
        let c = change(found: TrackTags(title: "New", bpm: "124"), fields: [.title, .bpm])
        #expect(c.fields == [.title, .bpm])
        #expect(c.values.title == "New")
        #expect(c.values.artist == "A")
        #expect(c.platform == .beatport)
        #expect(!c.isEmpty)
    }

    @Test func initDropsProposedFieldsEqualToOriginal() {
        let cover = Data([7, 7])
        let c = change(original: TrackTags(title: "Old", artist: "A", bpm: "124", cover: cover),
                       found: TrackTags(title: "Old", artist: "B", bpm: "124.00", cover: cover),
                       fields: [.title, .artist, .bpm, .cover])
        #expect(c.fields == [.artist])
        #expect(c.values.artist == "B")
    }

    @Test func emptyInit() {
        let c = PendingChange(original: TrackTags(title: "Old"))
        #expect(c.isEmpty)
        #expect(c.platform == nil)
    }

    @Test func excludeAndIncludeRestoresProposedValue() {
        var c = change(found: TrackTags(title: "New"), fields: [.title])
        c.exclude(.title)
        #expect(c.isEmpty)
        #expect(c.values.title == "New")
        c.include(.title)
        #expect(c.fields == [.title])
        #expect(c.fileChange(for: file).values.title == "New")
    }

    @Test func includeWithoutProposalIsNoOp() {
        var c = PendingChange(original: TrackTags(title: "Old"))
        c.include(.genre)
        c.include(.title)
        c.include(.cover)
        #expect(c.isEmpty)
    }

    @Test func setTextAddsField() {
        var c = PendingChange(original: TrackTags(title: "Old"))
        c.setText(.genre, "House")
        #expect(c.fields == [.genre])
        #expect(c.fileChange(for: file).values.genre == "House")
    }

    @Test func settingBackToOriginalRemovesFieldButKeepsValue() {
        var c = change(found: TrackTags(title: "New"), fields: [.title])
        c.setText(.title, "Old")
        #expect(c.isEmpty)
        #expect(c.values.title == "Old")
        c.setText(.title, "Other")
        #expect(c.fields == [.title])
    }

    @Test func settingBackUsesVerifyRules() {
        var c = PendingChange(original: TrackTags(bpm: "124"))
        c.setText(.bpm, "124.00")
        #expect(c.isEmpty)
    }

    @Test func emptyStringRemovesExistingTagButIsNoOpWhenOriginalEmpty() {
        var c = PendingChange(original: TrackTags(title: "Old"))
        c.setText(.title, "")
        #expect(c.fields == [.title])
        #expect(c.fileChange(for: file).values.title == "")
        c.setText(.genre, "")
        #expect(!c.fields.contains(.genre))
        c.setText(.genre, nil)
        #expect(!c.fields.contains(.genre))
    }

    @Test func setCoverAndBack() {
        let a = Data([1, 2, 3]), b = Data([9])
        var c = PendingChange(original: TrackTags(cover: a))
        c.setCover(b)
        #expect(c.fields == [.cover])
        #expect(c.fileChange(for: file).values.cover == b)
        c.setCover(a)
        #expect(c.isEmpty)
    }

    @Test func setCoverNilRemovesExistingCover() {
        var c = PendingChange(original: TrackTags(cover: Data([1])))
        c.setCover(nil)
        #expect(c.fields == [.cover])
        #expect(c.fileChange(for: file).values.cover == nil)
    }

    @Test func setCoverNilWithoutOriginalCoverIsEmpty() {
        var c = PendingChange(original: TrackTags())
        c.setCover(nil)
        #expect(c.isEmpty)
        #expect(!c.fields.contains(.cover))
    }

    @Test func fileChangeContainsExactlyFields() {
        var c = change(found: TrackTags(title: "New", genre: "House"), fields: [.title, .genre])
        c.exclude(.genre)
        let fc = c.fileChange(for: file)
        #expect(fc.file == file)
        #expect(fc.fields == [.title])
        #expect(fc.values.title == "New")
        #expect(fc.values.genre == nil)
        #expect(fc.values.artist == nil)
    }

    @Test func coverFromValidImageReturnsSameBytes() throws {
        let data = try png(side: 8)
        #expect(try PendingChange.cover(from: data) == data)
    }

    @Test func coverFromGarbageThrows() {
        #expect(throws: PendingChangeError.notAnImage) { try PendingChange.cover(from: Data([1, 2, 3, 4])) }
        #expect(throws: PendingChangeError.notAnImage) { try PendingChange.cover(from: Data()) }
    }

    @Test func largePNGPassesUnchanged() throws {
        let data = try png(side: 2500, noisy: true)
        #expect(data.count > 10_000_000)
        #expect(try PendingChange.cover(from: data) == data)
    }

    @Test func coverFromTIFFThrows() throws {
        let ctx = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let img = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))
        #expect(throws: PendingChangeError.notAnImage) { try PendingChange.cover(from: out as Data) }
    }
}
