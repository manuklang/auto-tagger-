# Review, Save, Undo & Cover Tools Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tagging produces reviewable proposals instead of writing; an explicit Save writes them atomically and verifies every field by re-reading; Undo restores the last save exactly; batch cover tools; M4A cover replacement fixed.

**Architecture:** TaggerCore gains `TagProposal`/`PendingChange` (pure staging logic), a proposal-only `TaggingEngine`, and a `TagWriter` actor (snapshot → atomic write → read-back verify → undo-last). The app's `LibraryModel` holds per-row pending changes and drives the writer; the inspector gets a "Änderungen" pane. `tagger-cli tag` runs the same pipeline live for end-to-end verification.

**Tech Stack:** Swift 6.4 (CLT only, no Xcode), SwiftUI macOS 26+ Liquid Glass, TagLib 2.3 via CTagLib shim, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-28-review-save-undo-covers-design.md` (extends `docs/superpowers/specs/2026-11-20-dj-autotagger-design.md`)

## Global Constraints

- Nothing is ever written to a music file except through `TagWriter.save` / `TagWriter.undoLast`, triggered by the user (Speichern / Rückgängig) or by `tagger-cli tag`.
- "gespeichert ✓" only when every written field (and cover bytes) re-reads equal under the comparison rules.
- Undo touches exactly the fields the last save wrote; fields that were empty before are removed again. Undo state is in memory only, one level.
- Writes stay atomic (existing `AudioFile.write`), only fields with non-nil values or explicit removals; existing sanitizing (trackNumber regex, positive BPM) still applies to proposals.
- Glass only on functional layer; at most one `.glassProminent` button visible at a time (Taggen when nothing pending, else Speichern). UI German. Under CLT use `@ViewState` (not `@State`/`@Entry`).
- Build: `swift build`, `swift test`; `Scripts/build-app.sh` must still succeed; `check_glass.py Sources/TaggerApp --target 26.0` clean.

## Review Focus

1. Save while a tagging run is still producing proposals → Save/Undo disabled while running; pending rows untouched by a later run unless re-tagged explicitly (Task 5).
2. A file changed on disk between proposal and save (e.g. edited in another app) → save writes only the pending fields; "alt" values in the snapshot are re-read at save time, not taken from proposal time, so Undo restores what was really there (Task 3).
3. Undo after the user re-tagged/edited the same files again → Undo is cleared as soon as any new save happens; after Undo the restored proposals are pending again (Tasks 3, 5).
4. Cover tool image that is not decodable or huge (e.g. 20 MB PNG) → rejected with message if undecodable; large images accepted unchanged (no silent recompression) (Task 4).
5. Closing the window / quitting with pending changes → confirmation dialog "Änderungen verwerfen?" (Task 6).

---

### Task 1: M4A cover replacement

**Files:** Modify `Sources/CTagLib/ctaglib.cpp` (`is_front_cover`, `ctl_set_cover`, `ctl_get_cover`); Test `Tests/TaggerCoreTests/AudioFileTests.swift`

- [ ] **Step 1: Failing tests:** extend `coverWriteKeepsOtherPictures` (or add `coverReplacesExisting`) parametrized over `["mp3","flac","m4a"]`: write cover A, then cover B → `readTags().cover == B` and front-cover/picture count for M4A == 1. Existing non-front-picture test stays mp3/flac.
- [ ] **Step 2:** Implement: a picture whose `pictureType` is missing/empty counts as front cover (`is_front_cover` returns true). Keep typed non-front pictures untouched.
- [ ] **Step 3:** `swift test --filter AudioFileTests` green; commit `fix: replace existing M4A cover instead of appending`.

### Task 2: Proposal-only engine

**Files:** Create `Sources/TaggerCore/Engine/TagProposal.swift`; Modify `Sources/TaggerCore/Engine/{TaggingEngine,TaggingOptions}.swift`, `Sources/TaggerCore/Audio/TrackTags.swift`; Test `Tests/TaggerCoreTests/TaggingEngineTests.swift`

**Interfaces — Produces:**
- `extension TrackTags { public subscript(text field: TagField) -> String? { get set } }` (all text fields; `.cover` not via this subscript)
- `public struct TagProposal: Sendable, Equatable { public let file: URL; public let found: TrackTags; public let fields: Set<TagField>; public let platform: PlatformID? }`
- `FileStatus`: replace `.tagged(PlatformID)` with `.proposed(PlatformID)`; keep `.pending, .running, .notFound, .failed(String)`.
- `TaggingEvent` gains `public let proposal: TagProposal?` (non-nil exactly when status is `.proposed` and `fields` non-empty; a match with no changes → `.proposed` with `proposal == nil`).
- `TaggingOptions.ignoreCoverSizeRule: Bool = false` — runtime-only, never persisted: exclude it from TaggingOptions' coding (custom CodingKeys or decodeIfPresent default false) and leave SettingsStore's stored keys unchanged; existing saved settings must still load.
- Engine no longer calls `AudioFile.write` and no longer checks writability.

- [ ] **Step 1: Failing tests:** update existing engine tests from "file has genre" to "proposal.found.genre / proposal.fields contains .genre"; add `engineNeverWrites` (run over all 5 fixtures with a matching stub; afterwards file bytes == before byte-for-byte); `ignoreCoverSizeRuleProposesSmallerCover` (existing 1000 px, new 500 px, flag on → `.cover ∈ fields`); `noChangesYieldsNilProposal`.
- [ ] **Step 2:** Implement; merge/sanitize logic unchanged; `ignoreCoverSizeRule` makes merge treat the cover like a text field (propose whenever decodable new cover exists and not onlyFillEmpty-blocked).
- [ ] **Step 3:** Fix compile fallout in `Sources/TaggerApp` minimally (`.tagged` → `.proposed`) so the build stays green; full suite green; commit.

### Task 3: TagWriter (save, verify, undo)

**Files:** Create `Sources/TaggerCore/Writing/{TagWriter,VerifyRules,FileChange}.swift`; Test `Tests/TaggerCoreTests/TagWriterTests.swift`

**Interfaces — Produces:**
- `public struct FileChange: Sendable { public let file: URL; public let values: TrackTags; public let fields: Set<TagField> }` — a field in `fields` with nil value (or `cover == nil` with `.cover ∈ fields`) means "remove".
- `public enum SaveStatus: Sendable, Equatable { case saved, verifyFailed([TagField]), failed(String) }`
- `public struct SaveResult: Sendable, Equatable { public let file: URL; public let status: SaveStatus }`
- `public actor TagWriter { public init(); public func save(_ changes: [FileChange]) -> [SaveResult]; public func undoLast() -> [SaveResult]; public var canUndo: Bool { get } }`
- `public enum VerifyRules { public static func equal(_ field: TagField, written: String?, readBack: String?) -> Bool }`

Behavior: `save` re-reads each file's current values for `fields` (snapshot taken at save time), writes atomically via `AudioFile.write`, re-reads with a fresh `AudioFile`, compares each field via `VerifyRules` and cover by bytes. Snapshot of the whole batch replaces the previous undo state only if at least one file was written. `undoLast` writes the snapshot back (same verify), then clears undo state. Files sequential (no concurrency) to keep order deterministic.

VerifyRules: trim whitespace; `bpm` compares as Double with tolerance 0.01 ("124.00" == "124"); `trackNumber` compares "n" or "n/m" numerically; `releaseDate` equal if read-back is a prefix-compatible form TagLib returns (e.g. written "2024-05-17" read "2024-05-17"; written "2024" read "2024"); everything else exact string equality; nil == "".

- [ ] **Step 1: Failing tests** (all 5 fixture formats, temp copies):
  - `saveVerifiesAllFields`: 16 text fields (valid values: trackNumber "3/12", releaseDate "2024-05-17", bpm "124") + 1×1 PNG cover → all `.saved`, read back equal.
  - `verifyFailureDetected`: inject a writer-under-test seam (`TagWriter(readBack:)` init taking a closure, default real) that returns a tampered value → `.verifyFailed([.genre])`.
  - `undoRestoresExactly`: file with title "Old", no genre, cover A → save title "New", genre "House", cover B → undo → title "Old", genre nil, cover A; album (not in fields) unchanged throughout.
  - `undoClearedAfterUndo` (canUndo false), `newSaveReplacesUndo`.
  - `snapshotTakenAtSaveTime`: change file on disk after building FileChange, before save → undo restores the on-disk value at save time.
  - `readOnlyFileFails` → `.failed`, other files still saved.
  - VerifyRules unit tests for each rule.
- [ ] **Step 2:** Implement. **Step 3:** suite green; commit.

### Task 4: PendingChange staging logic

**Files:** Create `Sources/TaggerCore/Writing/PendingChange.swift`; Test `Tests/TaggerCoreTests/PendingChangeTests.swift`

**Interfaces — Produces:**
- `public struct PendingChange: Sendable, Equatable { public var original: TrackTags; public var values: TrackTags; public var fields: Set<TagField>; public var platform: PlatformID? }`
  - `public init(original: TrackTags, proposal: TagProposal)`
  - `public mutating func setText(_ field: TagField, _ value: String?)` — adds field to `fields`; if value equals original (VerifyRules-equal), removes it.
  - `public mutating func exclude(_ field: TagField)` / `include(_ field: TagField)`
  - `public mutating func setCover(_ data: Data?)` — nil = remove; adds `.cover`; if equal bytes to original, removes `.cover`.
  - `public var isEmpty: Bool`; `public func fileChange(for file: URL) -> FileChange`
  - `public static func cover(from imageData: Data) throws -> Data` — validates via `CGImageSource` (decodable, ≥1 px), returns data unchanged; throws `PendingChangeError.notAnImage`.
- Also `public init(original: TrackTags)` (empty change, for cover tools on rows without proposal).

- [ ] **Step 1: Failing tests:** each method incl. "setting value back to original removes field", "setCover(nil) on file without cover → isEmpty", undecodable image throws, 20 MB PNG passes unchanged (generate in test via CGImage of 2500×2500).
- [ ] **Step 2:** Implement. **Step 3:** suite green; commit.

### Task 5: LibraryModel: proposals, save, undo, cover tools

**Files:** Modify `Sources/TaggerApp/Model/LibraryModel.swift` (split helpers into `Sources/TaggerApp/Model/LibraryModel+Covers.swift` if > ~250 lines)

**Interfaces — Consumes:** Tasks 2–4. **Produces** (used by Task 6):
- `enum RowStatus: Equatable { case waiting, running, proposed(PlatformID, changes: Int), noChanges(PlatformID), notFound, saved, verifyFailed([TagField]), failed(String), stopped }`
- `struct FileRow { id: URL; fileName, artist, title: String; status: RowStatus; pending: PendingChange?; original: TrackTags? }`
- `LibraryModel`: `var selection: Set<URL>`; `var isSaving: Bool`; `var canUndo: Bool`; `var pendingCount: Int` (rows with non-empty pending)
  - `func start(settings:)` — tags rows whose status is waiting/notFound/failed/stopped, or all selected rows if selection non-empty; never overwrites a row's existing pending change unless that row was explicitly selected.
  - `func save(onlySelection: Bool)`; `func undo()`; `func discard(rows: Set<URL>)`
  - `func setCover(imageData: Data, for rows: Set<URL>) throws`; `func removeCover(for rows: Set<URL>)`; `func refetchCovers(for rows: Set<URL>, settings:)` (runs engine with `fields: [.cover]`, `ignoreCoverSizeRule: true`, merges resulting cover into each row's pending change)
  - Save/Undo/Taggen/cover tools disabled while `isRunning || isSaving`. After save: rows `.saved` / `.verifyFailed` / `.failed`, pending cleared for saved rows, artist/title reloaded off-main. After undo: rows get their pending change back and status `.proposed`.
- One shared `TagWriter` instance per model.

- [ ] **Step 1:** Implement; keep existing stop behavior (in-flight rows → `.stopped`).
- [ ] **Step 2:** `swift build` green; commit. (No unit tests: app target; logic lives in Tasks 3–4.)

### Task 6: UI: review pane, toolbar, cover menu, shortcuts

**Files:** Create `Sources/TaggerApp/Views/{ChangesPane,CoverMenu,FieldRow}.swift`; Modify `ContentView.swift`, `FileTable.swift`, `OptionsInspector.swift`, `TaggerApp.swift`

- [ ] **Step 1:** `FileTable`: multi-selection bound to `model.selection`; columns Datei / Artist / Titel / Änderungen (count or "–") / Status (German labels: wartet, läuft, Vorschlag, keine Änderung, nicht gefunden, gespeichert ✓ green, Prüfung fehlgeschlagen: <Felder> red, Fehler, gestoppt); `.dropDestination(for: Data.self)` / image file URLs onto selected rows → `setCover`. Context menu: "Auswahl speichern", "Änderungen verwerfen", cover items.
- [ ] **Step 2:** Inspector with segmented picker "Änderungen" / "Optionen". `ChangesPane` for exactly one selected row: per changed field a `FieldRow` (Toggle include/exclude, field name, old value (strikethrough), editable `TextField` with new value bound to `setText`); cover section with old/new thumbnails (64 pt), "Bild wählen …", "Entfernen". Multiple selection → summary "n Dateien ausgewählt" + cover tools. No glass in the pane.
- [ ] **Step 3:** Toolbar: Taggen (prominent only when `pendingCount == 0`), Speichern (prominent when `pendingCount > 0`, label "Speichern (n)"), Rückgängig, Menu "Cover" (Bild wählen …, Cover entfernen, Cover neu von Plattform holen — disabled without selection). Commands: ⌘S save all, ⇧⌘S save selection, ⌘Z undo last save (replace standard undo group), all with German titles.
- [ ] **Step 4:** Window close / app quit with `pendingCount > 0` → confirmation "Ungespeicherte Änderungen verwerfen?" (Verwerfen / Abbrechen) via `NSApplicationDelegate.applicationShouldTerminate` and window delegate.
- [ ] **Step 5:** lint clean, `swift build`, `swift test` green; commit.

### Task 7: CLI live pipeline + bundle

**Files:** Modify `Sources/tagger-cli/main.swift`, `README.md`

- [ ] **Step 1:** `tagger-cli tag [--undo] <files…>`: builds sources from registry (all non-credential platforms in default order, env creds optional), runs `TaggingEngine` (proposal), prints per file the proposal (field: old → new), saves via `TagWriter`, prints each `SaveResult`, re-reads and prints final tags; with `--undo` immediately calls `undoLast()` and prints results + final tags. Exit code 0 only if all saves (and undos) are `.saved`.
- [ ] **Step 2:** Live run on temp copies (`$TMPDIR`) of each fixture renamed `Fisher - Losing It.<ext>` for mp3, flac, m4a, aif, wav → all `.saved`, then `--undo` run restores originals (compare `readTags` before/after equal). Paste outputs into report.
- [ ] **Step 3:** README section "Prüfen, Speichern, Rückgängig" (German); `./Scripts/build-app.sh` succeeds; commit.
