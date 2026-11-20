import Foundation
import TaggerCore

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func line(_ c: TrackCandidate, score: Double?) -> String {
    let t = c.tags
    var parts = ["[\(c.platform.rawValue)]", "\"\(c.title)\""]
    if let mix = c.mix { parts.append("mix=\(mix)") }
    parts.append("by \(c.artists.joined(separator: ", "))")
    var fields: [String] = []
    func add(_ k: String, _ v: String?) { if let v, !v.isEmpty { fields.append("\(k)=\(v)") } }
    if let d = c.duration { add("dur", String(format: "%.0fs", d)) }
    add("album", t.album); add("label", t.label); add("cat", t.catalogNumber)
    add("genre", t.genre); add("style", t.style); add("bpm", t.bpm); add("key", t.key)
    add("date", t.releaseDate); add("isrc", t.isrc); add("track", t.trackNumber)
    add("cover", c.coverURL?.absoluteString)
    let scoreText = score.map { String(format: "score=%.3f", $0) } ?? ""
    return ([parts.joined(separator: " "), scoreText] + fields).filter { !$0.isEmpty }.joined(separator: "\n    ")
}

func runSearch(platform: String, artist: String, title: String) async {
    guard let id = PlatformID(rawValue: platform.lowercased()) else {
        fail("Unknown platform '\(platform)'. Known: \(PlatformID.allCases.map(\.rawValue).joined(separator: ", "))")
    }
    let env = ProcessInfo.processInfo.environment
    let creds = Credentials(discogsToken: env["DISCOGS_TOKEN"],
                            spotifyClientID: env["SPOTIFY_CLIENT_ID"],
                            spotifySecret: env["SPOTIFY_SECRET"])
    guard let source = PlatformRegistry.make(id, credentials: creds) else {
        switch id {
        case .discogs: fail("Missing credentials: set DISCOGS_TOKEN.")
        case .spotify: fail("Missing credentials: set SPOTIFY_CLIENT_ID and SPOTIFY_SECRET.")
        default: fail("No source implemented for \(id.rawValue) yet.")
        }
    }

    let query = TrackQuery(artist: artist.isEmpty ? nil : artist, title: title, duration: nil)
    let matcher = Matcher(threshold: 0.85)
    do {
        let candidates = try await source.search(query)
        print("\(candidates.count) candidate(s) from \(id.displayName)")
        for (i, c) in candidates.enumerated() {
            print("\(i + 1). " + line(c, score: matcher.score(query, c)))
        }
        guard let best = matcher.best(query, in: candidates) else {
            print("\nNo candidate reaches the threshold (0.85) -> not found")
            return
        }
        let completed = try await source.complete(best)
        print("\nBest match, completed:\n" + line(completed, score: matcher.score(query, completed)))
    } catch is CancellationError {
        fail("Cancelled.")
    } catch {
        fail("Error: \(error)")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count == 4, args[0] == "search" else {
    fail("""
    Usage: tagger-cli search <platform> "<artist>" "<title>"
    Platforms: \(PlatformID.allCases.map(\.rawValue).joined(separator: ", "))
    Credentials via env: DISCOGS_TOKEN, SPOTIFY_CLIENT_ID, SPOTIFY_SECRET
    """, code: 2)
}
await runSearch(platform: args[1], artist: args[2], title: args[3])
