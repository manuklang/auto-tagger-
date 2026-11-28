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

// MARK: - tag

/// Everything the CLI compares to prove an undo restored a file: the first value of every text field,
/// the full value lists, and the front cover bytes.
struct FileState: Equatable {
    var tags: TrackTags
    var lists: [TagField: [String]]
    var cover: Data?
}

func captureState(_ url: URL) throws -> FileState {
    let audio = try AudioFile(url: url)
    var lists: [TagField: [String]] = [:]
    for field in TagField.allCases where field != .cover { lists[field] = try audio.readValues(field) }
    return FileState(tags: try audio.readTags(), lists: lists, cover: try audio.frontCover())
}

func describe(_ status: SaveStatus) -> String {
    switch status {
    case .saved: ".saved"
    case .verifyFailed(let fields): ".verifyFailed(\(fields.map(\.rawValue).joined(separator: ", ")))"
    case .failed(let message): ".failed(\(message))"
    }
}

func printFinal(_ state: FileState) {
    for field in TagField.allCases where field != .cover {
        print("    \(field.rawValue): \(state.tags[text: field].map { "\"\($0)\"" } ?? "-")")
    }
    print("    cover: \(state.cover?.count ?? 0) bytes")
}

/// Cover download for the engine, same as the app: 20 s timeout, generic User-Agent.
let loadCover: @Sendable (URL) async throws -> Data = { url in
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.setValue("AutoTagger/1.0", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: request)
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        throw URLError(.badServerResponse)
    }
    return data
}

func runTag(files: [URL], undo: Bool) async -> Bool {
    let env = ProcessInfo.processInfo.environment
    let creds = Credentials(discogsToken: env["DISCOGS_TOKEN"],
                            spotifyClientID: env["SPOTIFY_CLIENT_ID"],
                            spotifySecret: env["SPOTIFY_SECRET"])
    let options = SettingsStore.defaultOptions
    let sources = options.platforms.compactMap { PlatformRegistry.make($0, credentials: creds) }
    print("Platforms: " + sources.map { $0.id.rawValue }.joined(separator: ", "))

    var before: [URL: FileState] = [:]
    for file in files {
        do { before[file] = try captureState(file) } catch { fail("Cannot read \(file.path): \(error)") }
    }

    var proposals: [URL: TagProposal] = [:]
    let engine = TaggingEngine(sources: sources, options: options, coverLoader: loadCover)
    for await event in engine.run(files: files) {
        switch event.status {
        case .running, .pending: break
        case .proposed(let id):
            print("[\(event.file.lastPathComponent)] proposed by \(id.rawValue)"
                  + (event.platformErrors.isEmpty ? "" : " (errors: \(event.platformErrors.map { "\($0.key.rawValue): \($0.value)" }.sorted().joined(separator: "; ")))"))
            if let p = event.proposal { proposals[event.file] = p } else { print("  no field would change") }
        case .notFound:
            print("[\(event.file.lastPathComponent)] not found (errors: \(event.platformErrors))")
        case .failed(let message):
            print("[\(event.file.lastPathComponent)] failed: \(message) \(event.platformErrors)")
        }
    }

    var changes: [FileChange] = []
    for file in files {
        guard let p = proposals[file], let old = before[file] else { continue }
        print("\n== \(file.lastPathComponent): proposal from \(p.platform?.rawValue ?? "?")")
        for field in TagField.allCases where p.fields.contains(field) {
            if field == .cover {
                print("  cover: \(old.cover?.count ?? 0) bytes → \(p.found.cover?.count ?? 0) bytes")
            } else {
                print("  \(field.rawValue): \(old.tags[text: field] ?? "-") → \(p.found[text: field] ?? "-")")
            }
        }
        changes.append(FileChange(file: file, values: p.found, fields: p.fields))
    }
    guard !changes.isEmpty else { print("\nNo proposals, nothing to save."); return false }

    var ok = proposals.count == files.count
    if !ok { print("\nWARNING: only \(proposals.count) of \(files.count) file(s) got a proposal") }

    let writer = TagWriter()
    print("\n-- save")
    let saved = await writer.save(changes)
    for r in saved {
        print("  \(r.file.lastPathComponent): \(describe(r.status))")
        if r.status != .saved { ok = false }
    }
    for change in changes {
        print("\n-- read-back after save: \(change.file.lastPathComponent)")
        do { printFinal(try captureState(change.file)) } catch { print("  read failed: \(error)"); ok = false }
    }

    if undo {
        print("\n-- undo")
        let undone = await writer.undoLast()
        if undone.isEmpty {
            print("  UNDO: nothing to undo")
            ok = false
        }
        for r in undone {
            print("  \(r.file.lastPathComponent): \(describe(r.status))")
            if r.status != .saved { ok = false }
        }
        for change in changes {
            print("\n-- read-back after undo: \(change.file.lastPathComponent)")
            guard let old = before[change.file] else { continue }
            do {
                let now = try captureState(change.file)
                printFinal(now)
                var mismatches: [String] = []
                for field in TagField.allCases where field != .cover {
                    if now.tags[text: field] != old.tags[text: field] || now.lists[field] != old.lists[field] {
                        mismatches.append(field.rawValue)
                    }
                }
                if now.cover != old.cover { mismatches.append("cover") }
                if mismatches.isEmpty {
                    print("  UNDO OK: tags equal to pre-save state")
                } else {
                    print("  UNDO MISMATCH: \(mismatches.joined(separator: ", "))")
                    ok = false
                }
            } catch { print("  read failed: \(error)"); ok = false }
        }
    }
    return ok
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "tag" {
    var rest = Array(args.dropFirst())
    let undo = rest.contains("--undo")
    rest.removeAll { $0 == "--undo" }
    guard !rest.isEmpty else { fail("Usage: tagger-cli tag [--undo] <files...>", code: 2) }
    let ok = await runTag(files: rest.map { URL(fileURLWithPath: $0) }, undo: undo)
    exit(ok ? 0 : 1)
}
guard args.count == 4, args[0] == "search" else {
    fail("""
    Usage: tagger-cli search <platform> "<artist>" "<title>"
           tagger-cli tag [--undo] <files...>
    Platforms: \(PlatformID.allCases.map(\.rawValue).joined(separator: ", "))
    Credentials via env: DISCOGS_TOKEN, SPOTIFY_CLIENT_ID, SPOTIFY_SECRET
    """, code: 2)
}
await runSearch(platform: args[1], artist: args[2], title: args[3])
