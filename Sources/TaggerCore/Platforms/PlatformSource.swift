import Foundation

public protocol PlatformSource: Sendable {
    var id: PlatformID { get }
    func search(_ q: TrackQuery) async throws -> [TrackCandidate]
    /// Fetches missing details (e.g. from a detail page). Default: returns `c` unchanged.
    func complete(_ c: TrackCandidate) async throws -> TrackCandidate
}

extension PlatformSource {
    public func complete(_ c: TrackCandidate) async throws -> TrackCandidate { c }
}

/// Thrown by parsers when a response doesn't have the expected structure.
public enum PlatformError: Error, Equatable {
    case unexpectedFormat(String)
    case missingCredentials
}
