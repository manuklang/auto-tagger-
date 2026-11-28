import CTagLib
import Foundation
import ImageIO

public enum AudioFileError: Error {
    case cannotOpen(URL)
    case cannotSave(URL)
}

public struct AudioFile {
    public static let supportedExtensions: Set<String> =
        ["mp3", "flac", "aif", "aiff", "wav", "m4a", "mp4", "aac", "ogg"]

    public let url: URL

    public init(url: URL) throws {
        self.url = url
        // Validate eagerly so unsupported/corrupt files fail at construction.
        guard let h = ctl_open(url.path) else { throw AudioFileError.cannotOpen(url) }
        defer { ctl_close(h) }
        // TagLib accepts arbitrary bytes for some formats (e.g. MP3); require real audio.
        guard ctl_audio_length_ms(h) > 0 else { throw AudioFileError.cannotOpen(url) }
    }

    private func open() throws -> OpaquePointer {
        guard let h = ctl_open(url.path) else { throw AudioFileError.cannotOpen(url) }
        return h
    }

    public func readTags() throws -> TrackTags {
        let h = try open()
        defer { ctl_close(h) }
        var tags = TrackTags()
        for field in TagField.allCases {
            guard let key = field.propertyKey, let path = field.keyPath else { continue }
            if let raw = ctl_get(h, key) {
                tags[keyPath: path] = String(cString: raw)
                free(raw)
            }
        }
        tags.cover = Self.cover(of: h)
        return tags
    }

    /// Only the front cover, never a fallback to another picture (unlike `readTags().cover`).
    /// Used to snapshot and verify exactly what `write(_:fields: [.cover])` replaces or removes.
    public func frontCover() throws -> Data? {
        let h = try open()
        defer { ctl_close(h) }
        var len = 0
        guard let ptr = ctl_get_front_cover(h, &len) else { return nil }
        defer { free(ptr) }
        return Data(bytes: ptr, count: len)
    }

    /// Every value of a text field in file order (`readTags` only returns the first); [] if the field is empty.
    public func readValues(_ field: TagField) throws -> [String] {
        guard let key = field.propertyKey else { return [] }
        let h = try open()
        defer { ctl_close(h) }
        var count = 0
        guard let list = ctl_get_list(h, key, &count) else { return [] }
        defer { free(list) }
        return (0..<count).compactMap { i in
            guard let ptr = list[i] else { return nil }
            defer { free(ptr) }
            return String(cString: ptr)
        }
    }

    public func coverPixelSize() -> Int? {
        guard let h = try? open() else { return nil }
        defer { ctl_close(h) }
        guard let data = Self.cover(of: h),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let hgt = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return max(w, hgt)
    }

    /// Atomic: tags are written to a temp copy next to the original, which then replaces it.
    /// On any failure the original is untouched and the temp file is removed.
    public func write(_ tags: TrackTags, fields: Set<TagField>) throws {
        try atomicWrite { try Self.writeInPlace($0, tags, fields) }
    }

    /// Like `write(_:fields:)`, but each text field gets its full value list ([] or missing removes it).
    /// Only for `TagWriter`'s undo, which must restore multi-valued fields exactly.
    func write(lists: [TagField: [String]], cover: Data?, fields: Set<TagField>) throws {
        try atomicWrite { file in
            let h = try file.open()
            defer { ctl_close(h) }
            for field in TagField.allCases where fields.contains(field) {
                if let key = field.propertyKey {
                    Self.setList(h, key, lists[field] ?? [])
                } else if field == .cover {
                    Self.setCover(h, cover)
                }
            }
            guard ctl_save(h) else { throw AudioFileError.cannotSave(file.url) }
        }
    }

    private func atomicWrite(_ body: (AudioFile) throws -> Void) throws {
        let fm = FileManager.default
        // Replace the real target so a symlink stays a symlink.
        let target = url.resolvingSymlinksInPath()
        guard fm.isWritableFile(atPath: target.path) else { throw AudioFileError.cannotSave(url) }
        // Keep the extension last: TagLib picks the parser from it.
        let temp = target.deletingLastPathComponent()
            .appendingPathComponent(".autotagger-tmp-\(UUID().uuidString)-\(target.lastPathComponent)")
        defer { try? fm.removeItem(at: temp) }
        do {
            let attrs = try fm.attributesOfItem(atPath: target.path)
            try fm.copyItem(at: target, to: temp)
            try body(AudioFile(url: temp))
            _ = try fm.replaceItemAt(target, withItemAt: temp)
            var restore: [FileAttributeKey: Any] = [:]
            if let p = attrs[.posixPermissions] { restore[.posixPermissions] = p }
            if let c = attrs[.creationDate] { restore[.creationDate] = c }
            try? fm.setAttributes(restore, ofItemAtPath: target.path)
        } catch {
            throw AudioFileError.cannotSave(url)
        }
    }

    private static func writeInPlace(_ file: AudioFile, _ tags: TrackTags, _ fields: Set<TagField>) throws {
        let h = try file.open()
        defer { ctl_close(h) }
        for field in TagField.allCases where fields.contains(field) {
            if let key = field.propertyKey, let path = field.keyPath {
                ctl_set(h, key, tags[keyPath: path])
            } else if field == .cover {
                setCover(h, tags.cover)
            }
        }
        guard ctl_save(h) else { throw AudioFileError.cannotSave(file.url) }
    }

    /// Replaces (or with nil removes) only the front cover. The MIME type is derived from the bytes and the
    /// picture description is always "", so undo restores the cover bytes exactly but not the old description.
    private static func setCover(_ h: OpaquePointer, _ data: Data?) {
        guard let data else { ctl_set_cover(h, nil, 0, nil); return }
        let mime = mimeType(for: data)
        data.withUnsafeBytes { buf in
            ctl_set_cover(h, buf.bindMemory(to: UInt8.self).baseAddress, data.count, mime)
        }
    }

    private static func setList(_ h: OpaquePointer, _ key: String, _ values: [String]) {
        let cStrings = values.map { strdup($0) }
        defer { cStrings.forEach { free($0) } }
        cStrings.map { UnsafePointer($0) }.withUnsafeBufferPointer { buf in
            ctl_set_list(h, key, buf.baseAddress, buf.count)
        }
    }

    private static func cover(of h: OpaquePointer) -> Data? {
        var len = 0
        guard let ptr = ctl_get_cover(h, &len) else { return nil }
        defer { free(ptr) }
        return Data(bytes: ptr, count: len)
    }

    private static func mimeType(for data: Data) -> String {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
    }
}
