# Auto-Tagger

Native macOS-App (SwiftUI, Liquid Glass), die DJ-Tracks automatisch mit Metadaten aus Online-Plattformen taggt:
Titel, Artist, Label, Genre, BPM, Key, Erscheinungsdatum, Cover und mehr. Unterstützte Formate: MP3, FLAC, AIFF,
WAV, M4A/AAC und OGG. Dateien oder ganze Ordner in das Fenster ziehen, Felder und Plattformen wählen, "Taggen" drücken.

> **Wichtig: Erstelle vor dem ersten Lauf ein Backup deiner Musik!**
> Auto-Tagger schreibt die Tags direkt in die Originaldateien. Es gibt keine automatischen Sicherungskopien und
> keine Rückgängig-Funktion. Arbeite zuerst mit Kopien einiger Tracks, bevor du deine ganze Bibliothek taggst.
> Nicht ausgewählte Felder werden nie angefasst; Treffer unterhalb der eingestellten Strenge werden als
> "nicht gefunden" markiert statt falsch getaggt.

## Voraussetzungen

- macOS 26 oder neuer (Apple Silicon)
- Swift 6 Toolchain (Command Line Tools genügen, Xcode ist nicht nötig)
- [Homebrew](https://brew.sh) mit TagLib

## Bauen

```sh
brew install taglib
./Scripts/build-app.sh
open build/Auto-Tagger.app
```

Das Skript baut die App im Release-Modus, erzeugt das Icon, kopiert die benötigten Bibliotheken (TagLib) in das
Bundle, passt die Bibliothekspfade an und signiert die App ad hoc. Das Ergebnis liegt in `build/Auto-Tagger.app`
und kann nach `/Programme` verschoben werden. Beim ersten Start gegebenenfalls Rechtsklick > "Öffnen", da die
App nicht notarisiert ist.

Tests: `swift test`. Kommandozeilen-Variante: `swift run tagger-cli`.

## Zugangsdaten (optional)

Discogs und Spotify brauchen Schlüssel; ohne sie werden diese Plattformen übersprungen. Die Schlüssel gibst du in
den Einstellungen der App ein (Cmd+,). Sie werden ausschließlich im macOS-Schlüsselbund gespeichert.

- **Discogs-Token:** discogs.com > Settings > Developers > "Generate new token".
- **Spotify Client-ID und Client-Secret:** im [Spotify Developer Dashboard](https://developer.spotify.com/dashboard)
  eine App anlegen; Client-ID und Client-Secret stehen in den App-Einstellungen.

## Status der Plattformen

| Plattform | Status |
|---|---|
| Beatport, Bandcamp, Deezer, iTunes, MusicBrainz | funktionieren ohne Account |
| Discogs, Spotify | brauchen Token bzw. Client-ID/Secret |
| Traxsource, Juno Download | blockieren automatisierte Anfragen per Cloudflare und werden übersprungen |
| Beatsource | in Beatport aufgegangen, standardmäßig deaktiviert |

Pro Datei gewinnt die erste Plattform in der Prioritätsliste mit einem guten Treffer; die Reihenfolge lässt sich
in der Seitenleiste per Drag and Drop ändern. Fällt eine Plattform aus (Netzwerkfehler, Rate-Limit, geänderte
Seite), wird automatisch die nächste verwendet.
