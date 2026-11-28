import Foundation

public struct TrackTags: Equatable, Sendable {
    public var title, artist, album, albumArtist, remixer, label, genre, style: String?
    public var bpm, key, releaseDate, catalogNumber, isrc, trackNumber, publisher, url: String?
    public var cover: Data?

    public init(title: String? = nil, artist: String? = nil, album: String? = nil,
                albumArtist: String? = nil, remixer: String? = nil, label: String? = nil,
                genre: String? = nil, style: String? = nil, bpm: String? = nil,
                key: String? = nil, releaseDate: String? = nil, catalogNumber: String? = nil,
                isrc: String? = nil, trackNumber: String? = nil, publisher: String? = nil,
                url: String? = nil, cover: Data? = nil) {
        self.title = title; self.artist = artist; self.album = album
        self.albumArtist = albumArtist; self.remixer = remixer; self.label = label
        self.genre = genre; self.style = style; self.bpm = bpm; self.key = key
        self.releaseDate = releaseDate; self.catalogNumber = catalogNumber; self.isrc = isrc
        self.trackNumber = trackNumber; self.publisher = publisher; self.url = url
        self.cover = cover
    }
}

extension TrackTags {
    /// Read/write access to every text field by `TagField`; `.cover` is not reachable through this subscript.
    public subscript(text field: TagField) -> String? {
        get { field.keyPath.flatMap { self[keyPath: $0] } }
        set { if let path = field.keyPath { self[keyPath: path] = newValue } }
    }
}

public enum TagField: String, CaseIterable, Codable, Sendable {
    case title, artist, album, albumArtist, remixer, label, genre, style
    case bpm, key, releaseDate, catalogNumber, isrc, trackNumber, publisher, url
    case cover

    /// TagLib property key for text fields; nil for `cover`.
    var propertyKey: String? {
        switch self {
        case .title: "TITLE"
        case .artist: "ARTIST"
        case .album: "ALBUM"
        case .albumArtist: "ALBUMARTIST"
        case .remixer: "REMIXER"
        case .label: "LABEL"
        case .genre: "GENRE"
        case .style: "STYLE"
        case .bpm: "BPM"
        case .key: "INITIALKEY"
        case .releaseDate: "DATE"
        case .catalogNumber: "CATALOGNUMBER"
        case .isrc: "ISRC"
        case .trackNumber: "TRACKNUMBER"
        case .publisher: "PUBLISHER"
        case .url: "URL"
        case .cover: nil
        }
    }

    var keyPath: WritableKeyPath<TrackTags, String?>? {
        switch self {
        case .title: \.title
        case .artist: \.artist
        case .album: \.album
        case .albumArtist: \.albumArtist
        case .remixer: \.remixer
        case .label: \.label
        case .genre: \.genre
        case .style: \.style
        case .bpm: \.bpm
        case .key: \.key
        case .releaseDate: \.releaseDate
        case .catalogNumber: \.catalogNumber
        case .isrc: \.isrc
        case .trackNumber: \.trackNumber
        case .publisher: \.publisher
        case .url: \.url
        case .cover: nil
        }
    }
}
