# DJ Auto-Tagger Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Native macOS app (SwiftUI, Liquid Glass) that auto-tags DJ music files with metadata from Beatport, Beatsource, Traxsource, Juno, Bandcamp, MusicBrainz, Deezer, iTunes, Discogs and Spotify.

**Architecture:** One SwiftPM package. `CTagLib` (C++ shim, `extern "C"`) wraps Homebrew TagLib; `TaggerCore` holds models, matcher, one `PlatformSource` per platform and the `TaggingEngine`; `TaggerApp` is the SwiftUI executable; `tagger-cli` is a small executable for live platform checks. A script wraps the built binary into `Auto-Tagger.app`.

**Tech Stack:** Swift 6.4, SwiftUI (macOS 26+), Swift Testing (`import Testing`), TagLib 2.3 (Homebrew), SwiftSoup (HTML parsing, SPM), URLSession, Security.framework (Keychain).

**Spec:** `docs/superpowers/specs/2026-11-20-dj-autotagger-design.md`

## Global Constraints

- Platforms: `.macOS(.v26)`; anything macOS 27-only behind `if #available(macOS 27, *)`.
- Build with Command Line Tools only (no Xcode): `swift build`, `swift test`; TagLib via `brew install taglib`, linked with `pkg-config taglib`.
- Formats: MP3, FLAC, AIFF, WAV, M4A/AAC, OGG.
- Writing must be lossless: fields not selected are never touched.
- No silent wrong matches: below the strictness threshold → "nicht gefunden".
- Per-platform rate limit; one platform failing never affects the others.
- Liquid Glass: glass only on functional layer (sidebar, toolbar, buttons, progress bar); content (table) has no glass; only "Taggen"/"Stopp" uses `.glassProminent`.
- UI language German.
- Defaults (spec "Calls"): overwrite selected fields (option "nur leere Felder füllen"); cover only if none or new one larger; key as delivered, optional Camelot; first platform in priority with a good match wins, no merging; no backups, first-launch warning.
- Secrets (Discogs token, Spotify client id/secret) only in Keychain, service `local.autotagger`.
- HTTP User-Agent: generic `AutoTagger/1.0` (no personal data).

## Review Focus

1. Files with no tags and a filename without " - " → query from filename stem as title only, never crash. (Task 3)
2. Tracks with "feat.", "(Original Mix)", "(Extended Mix)", accents, "&" vs "and" must still match; a different mix (e.g. "Dub Mix" vs "Original Mix") must score lower than the exact mix. (Task 2)
3. Writing to a read-only file or unsupported/corrupt file → per-file error status, run continues. (Tasks 1, 7)
4. Network error / HTTP 429 / changed HTML on one platform → engine falls through to the next platform, file is not marked as error just because one source failed. (Task 7)
5. Stopping a running batch mid-way → no half-written file; in-flight files finish or are skipped cleanly. (Task 7)

---

### Task 1: Package, TagLib shim, AudioFile read/write

**Files:**
- Create: `Package.swift`, `Sources/CTagLib/include/ctaglib.h`, `Sources/CTagLib/ctaglib.cpp`, `Sources/CTagLib/module.modulemap` (if needed for pkg-config), `Sources/TaggerCore/Audio/TrackTags.swift`, `Sources/TaggerCore/Audio/AudioFile.swift`, `Scripts/make-fixtures.sh`, `Tests/TaggerCoreTests/AudioFileTests.swift`, `Tests/TaggerCoreTests/Fixtures/` (generated)

**Interfaces:**
- Produces:
  - `struct TrackTags: Equatable, Sendable { var title, artist, album, albumArtist, remixer, label, genre, style, bpm, key, releaseDate, catalogNumber, isrc, trackNumber, publisher, url: String?; var cover: Data? }`
  - `enum TagField: String, CaseIterable, Codable, Sendable` — one case per `TrackTags` property (including `cover`).
  - `struct AudioFile { init(url: URL) throws; func readTags() throws -> TrackTags; func coverPixelSize() -> Int? ; func write(_ tags: TrackTags, fields: Set<TagField>) throws }`
  - `enum AudioFileError: Error { case cannotOpen(URL), cannotSave(URL) }`
  - Supported extensions: `AudioFile.supportedExtensions: Set<String> = ["mp3","flac","aif","aiff","wav","m4a","mp4","aac","ogg"]`

- [ ] **Step 1:** `brew install taglib`; create `Package.swift` with targets `CTagLib` (C++17, `.systemLibrary` or `cxxSettings` + `linkerSettings` from `pkg-config --cflags --libs taglib`), `TaggerCore` (depends on CTagLib; SwiftSoup is added later in Task 6), `TaggerApp` (executable, placeholder `Sources/TaggerApp/main.swift` printing nothing for now), `tagger-cli` (executable, placeholder `Sources/tagger-cli/main.swift`), test target `TaggerCoreTests` with `Fixtures` as resources. `swift build` must succeed at the end of this task.
- [ ] **Step 2:** `Scripts/make-fixtures.sh` generates 1-second silent `silence.wav`, `.aiff`, `.flac`, `.m4a` with `afconvert`; MP3 fixture = 40 silent MPEG-1 Layer III frames written by the script (header `FF FB 90 64` + 413 zero bytes each). OGG: no encoder available → not covered by fixture tests (noted).
- [ ] **Step 3: Failing test** `roundTripAllFormats`: for each fixture copied to a temp dir, write `TrackTags(title:"T", artist:"A", label:"L", genre:"Tech House", bpm:"124", key:"A min", isrc:"GBABC2400001", cover: <1×1 PNG>)` with all fields, read back, `#expect` equality for each written field and `cover != nil`.
- [ ] **Step 4: Failing test** `untouchedFieldsSurvive`: write `title:"Old", album:"Keep"`, then write `title:"New"` with `fields: [.title]`, read → `title == "New"`, `album == "Keep"`.
- [ ] **Step 5: Failing test** `readOnlyFileThrows`: chmod 0444 copy, `#expect(throws: AudioFileError.self)` on write.
- [ ] **Step 6:** Implement shim: `ctl_open(path)`, `ctl_close`, `ctl_get(handle,key) -> char*` (caller frees), `ctl_set(handle,key,value)` (NULL removes), `ctl_get_cover(handle,&len)`, `ctl_set_cover(handle,data,len,mime)`, `ctl_save(handle) -> bool`. Use `TagLib::FileRef` + `PropertyMap` for text and `complexProperties("PICTURE")` for cover. Property keys: TITLE, ARTIST, ALBUM, ALBUMARTIST, REMIXER, LABEL, GENRE, STYLE (custom), BPM, INITIALKEY, DATE, CATALOGNUMBER, ISRC, TRACKNUMBER, PUBLISHER, URL (custom `WWWAUDIOFILE`→ use "URL").
- [ ] **Step 7:** Implement `AudioFile` on top; `coverPixelSize` decodes cover with `CGImageSource` and returns max(width,height).
- [ ] **Step 8:** `swift test` → all AudioFile tests pass.

### Task 2: Normalization and matcher

**Files:**
- Create: `Sources/TaggerCore/Matching/Normalize.swift`, `Sources/TaggerCore/Matching/Matcher.swift`, `Sources/TaggerCore/Models/TrackCandidate.swift`, `Sources/TaggerCore/Platforms/PlatformID.swift` (moved here from Task 4 because `TrackCandidate` needs it; interface exactly as listed in Task 4), `Tests/TaggerCoreTests/MatcherTests.swift`

**Interfaces:**
- Produces:
  - `struct TrackQuery: Sendable { var artist: String?; var title: String; var duration: TimeInterval? }`
  - `struct TrackCandidate: Sendable { var platform: PlatformID; var id: String; var tags: TrackTags; var title: String; var mix: String?; var artists: [String]; var duration: TimeInterval?; var coverURL: URL?; var detailURL: URL? }`
  - `enum Normalize { static func text(_ s: String) -> String; static func mix(_ title: String) -> String?; static func splitArtists(_ s: String) -> [String] }` — `text` lowercases, folds diacritics, removes feat./ft./featuring parts, maps `&`→`and`, strips punctuation (incl. en/em dash) and removes the neutral designator "original mix" only; other mix names stay. `mix` returns the normalized mix name from the last `(...)`/`[...]` group if it contains mix/edit/remix/dub/version/rework, else nil (so "Track (Original Mix)" → "original mix").
  - `struct Matcher { var threshold: Double  /* 0...1, default 0.85 */; var durationTolerance: TimeInterval? /* default nil, e.g. 10s */; func score(_ q: TrackQuery, _ c: TrackCandidate) -> Double; func best(_ q: TrackQuery, in: [TrackCandidate]) -> TrackCandidate? }`

- [ ] **Step 1: Failing tests:**
  - `Normalize.text("Beyoncé – Halo (Original Mix)") == "beyonce halo"`; `"feat."`/`"ft."`/`"featuring"` parts removed; `"&"` → `"and"`.
  - `splitArtists("A & B feat. C, D") == ["a","b","c","d"]`.
  - `best` picks `"Track (Original Mix)"` over `"Track (Dub Mix)"` for query title `"Track"`; picks `"Track (Dub Mix)"` for query `"Track (Dub Mix)"`.
  - Candidate with completely different artist → `best == nil` at threshold 0.85.
  - With `durationTolerance = 10`, candidate 30 s off → rejected.
- [ ] **Step 2:** Run, see failures.
- [ ] **Step 3:** Implement: title score = Jaro-Winkler (or normalized Levenshtein) on normalized title; mix words ("original mix", "extended mix", "radio edit") stripped for the base comparison, exact-mix bonus +0.05, mismatched explicit mix −0.1; artist score = best overlap of split artist sets (1.0 if any query artist ⊂ candidate artists); final = 0.6·title + 0.4·artist (title only if query has no artist).
- [ ] **Step 4:** Tests pass.

### Task 3: Query building and key conversion

**Files:**
- Create: `Sources/TaggerCore/Matching/QueryBuilder.swift`, `Sources/TaggerCore/Models/MusicalKey.swift`, `Tests/TaggerCoreTests/QueryBuilderTests.swift`, `Tests/TaggerCoreTests/MusicalKeyTests.swift`

**Interfaces:**
- Produces: `enum QueryBuilder { static func query(tags: TrackTags, fileURL: URL, duration: TimeInterval?) -> TrackQuery }`; `enum KeyFormat: String, Codable { case original, camelot }`; `enum MusicalKey { static func camelot(from: String) -> String? }`

- [ ] **Step 1: Failing tests:** tags with artist+title → used; no tags, filename `"01 - Artist - Title (Extended Mix).mp3"` → artist `"Artist"`, title `"Title (Extended Mix)"` (leading track number stripped); filename `"weird_name.flac"` → artist nil, title `"weird name"`. Key: `"A min"`, `"Am"`, `"A minor"` → `"8A"`; `"C maj"`/`"C"` → `"8B"`; `"F# min"`/`"Gb min"` → `"11A"`; garbage → nil.
- [ ] **Step 2:** Implement; duration read via `AVURLAsset` is done by the engine (Task 7), not here.
- [ ] **Step 3:** Tests pass.

### Task 4: HTTP layer, rate limiting, PlatformSource protocol

**Files:**
- Create (PlatformID.swift already exists from Task 2): `Sources/TaggerCore/Platforms/PlatformSource.swift`, `Sources/TaggerCore/Platforms/PlatformRegistry.swift`, `Sources/TaggerCore/Net/HTTPClient.swift`, `Sources/TaggerCore/Net/RateLimiter.swift`, `Tests/TaggerCoreTests/RateLimiterTests.swift`

**Interfaces:**
- Produces:
  - `enum PlatformID: String, CaseIterable, Codable, Sendable { case beatport, beatsource, traxsource, juno, bandcamp, musicbrainz, deezer, itunes, discogs, spotify; var displayName: String; var needsCredentials: Bool }` (true for discogs, spotify)
  - `protocol PlatformSource: Sendable { var id: PlatformID { get }; func search(_ q: TrackQuery) async throws -> [TrackCandidate]; func complete(_ c: TrackCandidate) async throws -> TrackCandidate /* default: returns c */ }`
  - `actor RateLimiter { init(minInterval: Duration); func wait() async }`
  - `struct HTTPClient: Sendable { init(limiter: RateLimiter, headers: [String:String] = [:]); func data(_ req: URLRequest) async throws -> Data; func json<T: Decodable>(_ req: URLRequest, as: T.Type) async throws -> T; func html(_ url: URL) async throws -> String }` — throws `HTTPError.status(Int)`; on 429 waits `Retry-After` (max 30 s) and retries once.
  - `PlatformRegistry.make(_ id: PlatformID, credentials: Credentials) -> PlatformSource?` (nil if credentials missing); `struct Credentials: Codable, Sendable { var discogsToken, spotifyClientID, spotifySecret: String? }`. In this task the registry returns nil for every platform (no sources exist yet); Tasks 5 and 6 add their cases.
  - `enum PlatformError: Error, Equatable { case unexpectedFormat(String), missingCredentials }` — thrown by parsers when a response doesn't have the expected structure.

- [ ] **Step 1: Failing test** `rateLimiterSpacesCalls`: 3 `wait()` calls with 100 ms interval take ≥ 200 ms.
- [ ] **Step 2:** Implement; default intervals: musicbrainz 1.1 s, discogs 1.1 s, others 0.3 s.
- [ ] **Step 3:** Test passes.

### Task 5: Platform sources (JSON APIs): MusicBrainz, Deezer, iTunes, Discogs, Spotify

**Files:**
- Modify: `Sources/TaggerCore/Platforms/PlatformRegistry.swift`, replace placeholder `Sources/tagger-cli/main.swift`
- Create: `Sources/TaggerCore/Platforms/{MusicBrainz,Deezer,ITunes,Discogs,Spotify}Source.swift`, `Tests/TaggerCoreTests/Fixtures/platforms/<platform>-search.json` (+ detail JSON where used), `Tests/TaggerCoreTests/PlatformParsingTests.swift`, `Sources/tagger-cli/main.swift`

**Interfaces:**
- Consumes: Task 4 protocol, `HTTPClient`.
- Produces: each source exposes `static func parseSearch(_ data: Data) throws -> [TrackCandidate]` (and `parseDetail` where applicable) so parsing is testable offline. `tagger-cli search <platform> "<artist>" "<title>"` prints candidates.

Endpoints (verify live with the CLI, reference: OneTagger source on GitHub):
- MusicBrainz: `https://musicbrainz.org/ws/2/recording?query=artist:"…" AND recording:"…"&fmt=json&inc=releases+isrcs`, release details `ws/2/release/{id}?inc=labels+genres&fmt=json`; cover `https://coverartarchive.org/release/{id}/front-500`.
- Deezer: `https://api.deezer.com/search?q=artist:"…" track:"…"`; complete via `track/{id}` (bpm, isrc, release_date) and `album/{id}` (label, genres, cover_xl).
- iTunes: `https://itunes.apple.com/search?term=…&entity=song&limit=25`; artworkUrl100 → replace `100x100` with `1000x1000`.
- Discogs: `https://api.discogs.com/database/search?type=release&artist=…&track=…` with `Authorization: Discogs token=…`; complete via `releases/{id}` (labels[0].name, catno, genres, styles, tracklist position/duration, images[0]).
- Spotify: token `POST https://accounts.spotify.com/api/token` (client credentials, cached until expiry); `GET https://api.spotify.com/v1/search?type=track&q=artist:… track:…`; ISRC, album, release date, cover.

- [ ] **Step 1:** Capture one real search response per platform into fixtures (using curl, generic UA).
- [ ] **Step 2: Failing tests** per platform: `parseSearch(fixture)` returns ≥1 candidate; first candidate has non-empty title and artists, and the platform-specific fields that response carries (e.g. Deezer `duration`, iTunes `coverURL` contains `1000x1000`, Discogs `label` + `catalogNumber` after `parseDetail`).
- [ ] **Step 3:** Implement sources + CLI.
- [ ] **Step 4:** Tests pass; live check each with CLI for "Fisher" / "Losing It".

### Task 6: Platform sources (web): Beatport, Beatsource, Traxsource, Juno, Bandcamp

**Files:**
- Modify: `Package.swift` (add SwiftSoup dependency to TaggerCore), `Sources/TaggerCore/Platforms/PlatformRegistry.swift`
- Create: `Sources/TaggerCore/Platforms/{Beatport,Beatsource,Traxsource,Juno,Bandcamp}Source.swift`, fixtures `<platform>-search.html` / `.json`, extend `PlatformParsingTests.swift`

Endpoints:
- Beatport: `https://www.beatport.com/search/tracks?q=…`; parse `<script id="__NEXT_DATA__">` JSON → `props.pageProps.dehydratedState.queries[*].state.data.data` (tracks: track_name, mix_name, artists, remixers, bpm, key_name, genre, sub_genre, label, release name/image, publish_date, isrc, length_ms, catalog_number if present). Beatport delivers genre and key directly — most important platform for DJs.
- Beatsource: same structure at `https://www.beatsource.com/search/tracks?q=…`.
- Traxsource: `https://www.traxsource.com/search/tracks?term=…` → rows `div.trk-row` (title, version, artists, label, key, bpm, genre, release date, duration); detail page for catalog number & cover.
- Juno: `https://www.junodownload.com/search/?q[all][]=…&solrorder=relevancy&items_per_page=50` → product rows (artist, title, label, catno, release date, genre, bpm, cover).
- Bandcamp: `POST https://bandcamp.com/api/bcsearch_public_api/1/autocomplete_elastic` body `{"search_text":"…","search_filter":"t","full_page":false,"fan_id":null}`; complete via track page `data-tralbum` / `ld+json` (release date, label/band, tags as genre, cover).

- [ ] **Step 1:** Capture fixtures.
- [ ] **Step 2: Failing tests:** each parser returns ≥1 candidate with title + artists; Beatport and Traxsource candidates carry non-nil `bpm`, `key`, `genre`, `label`; Beatport `mix` set (e.g. "Original Mix"); a fixture with the `__NEXT_DATA__` script missing → `parseSearch` throws `PlatformError.unexpectedFormat` (not crash).
- [ ] **Step 3:** Implement with SwiftSoup / JSONSerialization.
- [ ] **Step 4:** Tests pass; live CLI check.

### Task 7: TaggingEngine

**Files:**
- Create: `Sources/TaggerCore/Engine/TaggingOptions.swift`, `Sources/TaggerCore/Engine/TaggingEngine.swift`, `Sources/TaggerCore/Engine/FileScanner.swift`, `Tests/TaggerCoreTests/TaggingEngineTests.swift`

**Interfaces:**
- Consumes: Tasks 1–4 types.
- Produces:
  - `struct TaggingOptions: Codable, Sendable { var platforms: [PlatformID] /* priority order, enabled only */; var fields: Set<TagField>; var onlyFillEmpty = false; var threshold = 0.85; var durationTolerance: TimeInterval? = nil; var keyFormat: KeyFormat = .original; var concurrency = 4 }`
  - `enum FileStatus: Sendable, Equatable { case pending, running, tagged(PlatformID), notFound, failed(String) }`
  - `struct TaggingEvent: Sendable { let file: URL; let status: FileStatus }`
  - `enum FileScanner { static func audioFiles(in urls: [URL]) -> [URL] }` (recursive, `AudioFile.supportedExtensions`, sorted)
  - `final class TaggingEngine: Sendable { init(sources: [PlatformSource], options: TaggingOptions, coverLoader: @Sendable (URL) async throws -> Data); func run(files: [URL]) -> AsyncStream<TaggingEvent> }` — cancellation of the consuming task stops scheduling new files; a file is written only after all its data is fetched (no partial write).
  - Merge rule: `static func merge(existing: TrackTags, found: TrackTags, fields: Set<TagField>, onlyFillEmpty: Bool, existingCoverSize: Int?, newCoverSize: Int?) -> (TrackTags, Set<TagField>)`

- [ ] **Step 1: Failing tests** (with stub `PlatformSource`s, temp-dir copies of fixtures):
  - `firstMatchingPlatformWins`: stub A returns no candidates, stub B returns match → status `.tagged(B)`, file has B's genre.
  - `failingPlatformFallsThrough`: stub A throws `HTTPError.status(429)`, B matches → `.tagged(B)`.
  - `noMatchIsNotFound`: all return poor candidates → `.notFound`, file unchanged.
  - `unwritableFileFails`: read-only file → `.failed(...)`, other files still tagged.
  - `onlyFillEmptyKeepsExisting`: existing genre "House", found "Tech House", `onlyFillEmpty` → stays "House".
  - `coverOnlyIfLarger`: existing 1000 px, new 500 px → not replaced; existing nil → written.
  - `camelotKeyWritten`: keyFormat `.camelot`, found "A min" → file key "8A".
  - `cancelStopsScheduling`: 20 files, slow stub, cancel after first event → fewer than 20 `.tagged` events, every written file reads back complete.
- [ ] **Step 2:** Implement with `withTaskGroup` limited to `concurrency`; per file: read tags + duration (`AVURLAsset.load(.duration)`), build query, iterate platforms → `search` → `Matcher.best` → `complete` → load cover → merge → write.
- [ ] **Step 3:** Tests pass.

### Task 8: Settings, Keychain, persisted options

**Files:**
- Create: `Sources/TaggerCore/Settings/Keychain.swift`, `Sources/TaggerApp/Model/AppSettings.swift`, `Tests/TaggerCoreTests/KeychainTests.swift`

**Interfaces:**
- Produces: `enum Keychain { static func set(_ v: String?, account: String); static func get(account: String) -> String? }` (service `local.autotagger`; accounts `discogsToken`, `spotifyClientID`, `spotifySecret`); `@Observable final class AppSettings { var options: TaggingOptions; var platformOrder: [PlatformID]; var enabled: Set<PlatformID>; var hasSeenBackupWarning: Bool; var credentials: Credentials }` persisted as JSON in `UserDefaults` (secrets excluded).

- [ ] **Step 1: Failing test** `keychainRoundTrip` with account `test-<uuid>`: set → get equal; set nil → get nil.
- [ ] **Step 2:** Implement; default platform order: beatport, traxsource, beatsource, juno, discogs, bandcamp, spotify, deezer, itunes, musicbrainz; default fields: all.
- [ ] **Step 3:** Test passes.

### Task 9: SwiftUI app with Liquid Glass

**Files:**
- Delete: placeholder `Sources/TaggerApp/main.swift`
- Create: `Sources/TaggerApp/TaggerApp.swift`, `Sources/TaggerApp/Model/LibraryModel.swift`, `Sources/TaggerApp/Views/{ContentView,PlatformSidebar,FileTable,OptionsInspector,ProgressBar,DropZone,SettingsView,BackupWarning}.swift`

**Interfaces:**
- Consumes: `TaggingEngine`, `FileScanner`, `AppSettings`, `PlatformRegistry`.
- Produces: `@Observable @MainActor final class LibraryModel { var rows: [FileRow]; var isRunning: Bool; var counts: (done: Int, found: Int, notFound: Int, failed: Int); func add(_ urls: [URL]); func clear(); func start(settings: AppSettings); func stop() }`; `struct FileRow: Identifiable { id: URL; fileName, artist, title: String; status: FileStatus }`

Layout per spec sketch:
- [ ] **Step 1:** `NavigationSplitView`: sidebar `List` of platforms with `Toggle`, `.onMove` reorder, key symbol + "Schlüssel fehlt" for missing credentials (click opens Settings). No custom background on the sidebar.
- [ ] **Step 2:** Detail: `Table(rows)` columns Datei / Artist / Titel / Status (SF Symbols: checkmark.circle tagged + platform name, xmark.circle not found, exclamationmark.triangle failed, progress spinner running). Empty → `DropZone` (`ContentUnavailableView` style, "Dateien oder Ordner hierher ziehen"). `.dropDestination(for: URL.self)` on the whole detail.
- [ ] **Step 3:** `.inspector(isPresented:)` with `OptionsInspector`: field toggles grouped (Basis / DJ / Release / Cover), "Nur leere Felder füllen", Strenge slider 0.6–1.0, Längenabgleich toggle + tolerance, Key-Format picker.
- [ ] **Step 4:** Toolbar: "Dateien hinzufügen" (`fileImporter`, folders + files, multiple), "Liste leeren", inspector toggle; primary `Button("Taggen")`/`Button("Stopp")` with `.buttonStyle(.glassProminent)`, disabled when no files or no enabled platform.
- [ ] **Step 5:** `ProgressBar`: `GlassEffectContainer { HStack { ProgressView(value:) ; Text("142 / 500 · 120 gefunden · 22 nicht gefunden") }.glassEffect(.regular, in: .capsule) }` in `.safeAreaInset(edge: .bottom)`, shown with `withAnimation` when running/just finished; text `.primary` only.
- [ ] **Step 6:** `Settings` scene: `Form` with `SecureField`s for Discogs token, Spotify client id/secret, links to where to get them. First-launch `BackupWarning` sheet.
- [ ] **Step 7:** Run `python3 <liquid-glass-skill>/scripts/check_glass.py Sources/TaggerApp --target 26.0` → clean. `swift build` → success.

### Task 10: App bundle and end-to-end check

**Files:**
- Create: `Scripts/build-app.sh`, `Resources/Info.plist`, `README.md`

- [ ] **Step 1:** `build-app.sh`: `swift build -c release --product TaggerApp`, assemble `build/Auto-Tagger.app/Contents/{MacOS,Resources,Info.plist}` (bundle id `local.autotagger`, `LSMinimumSystemVersion` 26.0, name "Auto-Tagger"), copy `libtag*.dylib` into `Contents/Frameworks` and fix rpath with `install_name_tool`, ad-hoc sign `codesign -s - --deep`.
- [ ] **Step 2:** Launch the app, drop a folder with copies of real tracks, run with Beatport first → statuses appear, progress bar shows, tags readable in Finder/Music.
- [ ] **Step 3:** README: build steps, where to get Discogs/Spotify keys, warning to back up.
