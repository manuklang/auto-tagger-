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
        ctl_close(h)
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

    public func write(_ tags: TrackTags, fields: Set<TagField>) throws {
        let h = try open()
        defer { ctl_close(h) }
        for field in TagField.allCases where fields.contains(field) {
            if let key = field.propertyKey, let path = field.keyPath {
                if let value = tags[keyPath: path] {
                    ctl_set(h, key, value)
                } else {
                    ctl_set(h, key, nil)
                }
            } else if field == .cover {
                if let data = tags.cover {
                    let mime = Self.mimeType(for: data)
                    data.withUnsafeBytes { buf in
                        ctl_set_cover(h, buf.bindMemory(to: UInt8.self).baseAddress, data.count, mime)
                    }
                } else {
                    ctl_set_cover(h, nil, 0, nil)
                }
            }
        }
        guard ctl_save(h) else { throw AudioFileError.cannotSave(url) }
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
