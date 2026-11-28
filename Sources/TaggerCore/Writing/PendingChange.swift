import CoreGraphics
import Foundation
import ImageIO

public enum PendingChangeError: Error, Equatable, Sendable {
    case notAnImage
}

/// Reviewed-but-unsaved tag edits for one file. `values` holds what the user sees (original, overlaid with
/// proposed or typed values); `fields` is the subset that will be written on save.
public struct PendingChange: Sendable, Equatable {
    public var original: TrackTags
    public var values: TrackTags
    public var fields: Set<TagField>
    public var platform: PlatformID?

    /// An empty change (nothing pending), e.g. for cover tools on rows without a proposal.
    public init(original: TrackTags) {
        self.original = original
        self.values = original
        self.fields = []
        self.platform = nil
    }

    public init(original: TrackTags, proposal: TagProposal) {
        self.init(original: original)
        platform = proposal.platform
        for field in proposal.fields {
            if field == .cover {
                values.cover = proposal.found.cover
            } else {
                values[text: field] = proposal.found[text: field]
            }
        }
        // Same normalization as include/setText: a proposed value equal to the original is no change.
        for field in proposal.fields { refresh(field) }
    }

    /// Stores the value as typed; the field is pending unless it equals the original.
    public mutating func setText(_ field: TagField, _ value: String?) {
        guard field != .cover else { return }
        values[text: field] = value
        refresh(field)
    }

    /// Takes the field out of the save; its proposed/typed value is remembered for `include`.
    public mutating func exclude(_ field: TagField) {
        fields.remove(field)
    }

    /// Puts the field back into the save if its remembered value differs from the original.
    public mutating func include(_ field: TagField) {
        refresh(field)
    }

    /// `nil` removes the cover; a no-op when it matches the original bytes.
    public mutating func setCover(_ data: Data?) {
        values.cover = data
        refresh(.cover)
    }

    public var isEmpty: Bool { fields.isEmpty }

    /// Values for exactly `fields`.
    public func fileChange(for file: URL) -> FileChange {
        var out = TrackTags()
        for field in fields {
            if field == .cover {
                out.cover = values.cover
            } else {
                out[text: field] = values[text: field]
            }
        }
        return FileChange(file: file, values: out, fields: fields)
    }

    /// Validates that the data is a JPEG or PNG that decodes as an image of at least 1 px; returns it
    /// unchanged (no re-encoding). Other formats would be embedded under a wrong MIME type.
    public static func cover(from imageData: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == "public.jpeg" || type == "public.png",
              CGImageSourceGetCount(source) >= 1,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width >= 1, image.height >= 1
        else { throw PendingChangeError.notAnImage }
        return imageData
    }

    private mutating func refresh(_ field: TagField) {
        if matchesOriginal(field) { fields.remove(field) } else { fields.insert(field) }
    }

    private func matchesOriginal(_ field: TagField) -> Bool {
        if field == .cover { return values.cover == original.cover }
        return VerifyRules.equal(field, written: values[text: field], readBack: original[text: field])
    }
}
