import Foundation

public enum QueryBuilder {
    public static func query(tags: TrackTags, fileURL: URL, duration: TimeInterval?) -> TrackQuery {
        let tagTitle = nonEmpty(tags.title)
        let tagArtist = nonEmpty(tags.artist)
        let parsed = parseFilename(fileURL)
        if let tagTitle {
            // No artist tag: an "Artist - Title" filename supplies it (title still comes from the tag).
            return TrackQuery(artist: tagArtist ?? parsed.artist, title: tagTitle, duration: duration)
        }
        var title = parsed.title
        if title.isEmpty {
            title = fileURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespaces)
            if title.isEmpty { title = fileURL.lastPathComponent }
        }
        return TrackQuery(artist: tagArtist ?? parsed.artist, title: title, duration: duration)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func parseFilename(_ url: URL) -> (artist: String?, title: String) {
        var stem = url.deletingPathExtension().lastPathComponent
        // Leading track number, e.g. "01 - ", "02. ", "3_".
        stem = stem.replacingOccurrences(of: "^\\s*\\d{1,3}\\s*[-._)]\\s*", with: "", options: .regularExpression)
        stem = stem.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)

        if let r = stem.range(of: " - ") {
            let artist = String(stem[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let title = String(stem[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !artist.isEmpty && !title.isEmpty { return (artist, title) }
        }
        let title = stem.replacingOccurrences(of: " - ", with: " ")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return (nil, title)
    }
}
