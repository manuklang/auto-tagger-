import AVFoundation
import Foundation
import ImageIO

/// Tags files by querying platforms in priority order; the first good match wins (no merging across platforms).
///
/// The engine only produces proposals (`TagProposal`); it never writes to a file.
///
/// Cancellation: terminating the stream (consumer breaks out, or its task is cancelled) cancels the run.
/// No further files are started. A file that is in flight is dropped: it emits nothing after its
/// `.running` event.
public final class TaggingEngine: Sendable {
    private let sources: [PlatformSource]
    private let options: TaggingOptions
    private let coverLoader: @Sendable (URL) async throws -> Data

    public init(sources: [PlatformSource], options: TaggingOptions,
                coverLoader: @escaping @Sendable (URL) async throws -> Data) {
        self.sources = sources
        self.options = options
        self.coverLoader = coverLoader
    }

    public func run(files: [URL]) -> AsyncStream<TaggingEvent> {
        AsyncStream { continuation in
            let blocked = BlockedPlatforms()
            let task = Task {
                let limit = max(1, options.concurrency)
                await withTaskGroup(of: Void.self) { group in
                    var running = 0
                    for file in files {
                        if Task.isCancelled { break }
                        if running >= limit { await group.next(); running -= 1 }
                        if Task.isCancelled { break }
                        group.addTask { await self.process(file, blocked: blocked, continuation: continuation) }
                        running += 1
                    }
                    await group.waitForAll()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Per file

    private func process(_ file: URL, blocked: BlockedPlatforms,
                         continuation: AsyncStream<TaggingEvent>.Continuation) async {
        continuation.yield(TaggingEvent(file: file, status: .running))
        guard let event = await tag(file, blocked: blocked), !Task.isCancelled else { return }
        continuation.yield(event)
    }

    /// nil = cancelled.
    private func tag(_ file: URL, blocked: BlockedPlatforms) async -> TaggingEvent? {
        let audio: AudioFile
        let existing: TrackTags
        do {
            audio = try AudioFile(url: file)
            existing = try audio.readTags()
        } catch {
            return TaggingEvent(file: file, status: .failed("Datei nicht lesbar"))
        }
        let duration = await Self.duration(of: file)
        if Task.isCancelled { return nil }
        let query = QueryBuilder.query(tags: existing, fileURL: file, duration: duration)
        let matcher = Matcher(threshold: options.threshold, durationTolerance: options.durationTolerance)

        var errors: [PlatformID: String] = [:]
        var failedCount = 0
        let ordered = options.platforms.compactMap { id in sources.first { $0.id == id } }
        for source in ordered {
            if Task.isCancelled { return nil }
            // Blocked earlier in this run (bot protection): don't hammer it again for every file.
            if await blocked.contains(source.id) { failedCount += 1; continue }
            let found: TrackCandidate
            do {
                guard let hit = matcher.best(query, in: try await source.search(query)) else { continue }
                found = try await source.complete(hit)
            } catch is CancellationError {
                return nil
            } catch {
                errors[source.id] = Self.describe(error)
                failedCount += 1
                if case PlatformError.unexpectedFormat("blocked") = error { await blocked.insert(source.id) }
                continue
            }

            var foundTags = Self.sanitized(found.tags)
            if options.keyFormat == .camelot, let key = foundTags.key, let camelot = MusicalKey.camelot(from: key) {
                foundTags.key = camelot
            }

            var existingCoverSize: Int?
            var newCoverSize: Int?
            if options.fields.contains(.cover), let coverURL = found.coverURL,
               existing.cover == nil || !options.onlyFillEmpty {
                do {
                    let data = try await coverLoader(coverURL)
                    if !Self.isJPEGOrPNG(data) {
                        // The writer embeds JPEG/PNG only; anything else is not proposed.
                        errors[source.id] = "cover: kein JPEG/PNG"
                    } else if let size = Self.pixelSize(of: data) {
                        foundTags.cover = data
                        newCoverSize = size
                        existingCoverSize = existing.cover == nil ? nil : audio.coverPixelSize()
                    } else {
                        // HTML/JSON error pages etc. must never be embedded as an image.
                        errors[source.id] = "cover: kein Bild"
                    }
                } catch is CancellationError {
                    return nil
                } catch {
                    errors[source.id] = "cover: " + Self.describe(error)
                }
            }

            // Everything is fetched; a cancelled file emits nothing. The engine never writes.
            if Task.isCancelled { return nil }
            let (_, proposed) = Self.merge(existing: existing, found: foundTags, fields: options.fields,
                                          onlyFillEmpty: options.onlyFillEmpty,
                                          existingCoverSize: existingCoverSize, newCoverSize: newCoverSize,
                                          ignoreCoverSizeRule: options.ignoreCoverSizeRule)
            // Fields whose value already equals the file's are not changes.
            let changed = proposed.filter { Self.differs($0, existing: existing, found: foundTags) }
            let proposal = changed.isEmpty ? nil
                : TagProposal(file: file, found: foundTags, fields: changed, platform: source.id)
            let coverCurrent = foundTags.cover != nil && foundTags.cover == existing.cover
            return TaggingEvent(file: file, status: .proposed(source.id), platformErrors: errors, proposal: proposal,
                                coverAlreadyCurrent: coverCurrent)
        }
        // Every platform failed (offline, blocked, ...): that is not "not found".
        if !ordered.isEmpty, failedCount == ordered.count {
            return TaggingEvent(file: file, status: .failed("Alle Plattformen fehlgeschlagen"), platformErrors: errors)
        }
        return TaggingEvent(file: file, status: .notFound, platformErrors: errors)
    }

    // MARK: - Merge

    /// Returns the tags to write and the fields to write. Only fields with a non-nil new value are ever
    /// returned (AudioFile.write would otherwise remove them).
    public static func merge(existing: TrackTags, found: TrackTags, fields: Set<TagField>, onlyFillEmpty: Bool,
                             existingCoverSize: Int?, newCoverSize: Int?,
                             ignoreCoverSizeRule: Bool = false) -> (TrackTags, Set<TagField>) {
        var result = existing
        var toWrite = Set<TagField>()
        for field in fields {
            if field == .cover {
                // Only decodable images (known pixel size) are ever written.
                guard let newCover = found.cover, !newCover.isEmpty, let new = newCoverSize else { continue }
                if existing.cover != nil {
                    if onlyFillEmpty { continue }
                    // Replace only with a strictly larger image; unknown existing size never replaces
                    // (unless the user explicitly lifted the size rule).
                    if !ignoreCoverSizeRule {
                        guard let old = existingCoverSize, new > old else { continue }
                    }
                }
                result.cover = newCover
                toWrite.insert(.cover)
            } else if let path = field.keyPath {
                guard let value = found[keyPath: path]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty else { continue }
                if onlyFillEmpty, let old = existing[keyPath: path],
                   !old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                result[keyPath: path] = value
                toWrite.insert(field)
            }
        }
        return (result, toWrite)
    }

    // MARK: - Helpers

    private static func differs(_ field: TagField, existing: TrackTags, found: TrackTags) -> Bool {
        if field == .cover { return existing.cover != found.cover }
        func norm(_ v: String?) -> String? { v?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return norm(existing[text: field]) != norm(found[text: field])
    }

    /// Last line of defence for numeric tags: a malformed track number or BPM from any source is dropped
    /// (merge only writes non-nil values), so it can never replace or delete the numeric tag in the file.
    static func sanitized(_ tags: TrackTags) -> TrackTags {
        var t = tags
        t.trackNumber = PlatformSupport.trackNumber(t.trackNumber)
        if let bpm = t.bpm?.trimmingCharacters(in: .whitespaces), let v = Double(bpm), v.isFinite, v > 0 {
            t.bpm = bpm
        } else {
            t.bpm = nil
        }
        return t
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case let HTTPError.status(code): return "HTTP \(code)"
        case let HTTPError.transport(msg): return msg
        case HTTPError.invalidResponse: return "ungültige Antwort"
        case let HTTPError.decoding(msg): return msg
        case let PlatformError.unexpectedFormat(msg): return msg
        case PlatformError.missingCredentials: return "Zugangsdaten fehlen"
        default: return error.localizedDescription
        }
    }

    static func isJPEGOrPNG(_ data: Data) -> Bool {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(src) as String? else { return false }
        return type == "public.jpeg" || type == "public.png"
    }

    static func pixelSize(of data: Data) -> Int? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return max(w, h)
    }

    static func duration(of file: URL) async -> TimeInterval? {
        guard let time = try? await AVURLAsset(url: file).load(.duration) else { return nil }
        let seconds = time.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }
}

/// Platforms that answered with a bot challenge during the current run.
private actor BlockedPlatforms {
    private var ids = Set<PlatformID>()
    func contains(_ id: PlatformID) -> Bool { ids.contains(id) }
    func insert(_ id: PlatformID) { ids.insert(id) }
}
