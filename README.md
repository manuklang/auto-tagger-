# Auto-Tagger

Native macOS-App (SwiftUI, Liquid Glass), die DJ-Tracks automatisch mit Metadaten aus Online-Plattformen taggt:
Titel, Artist, Label, Genre, BPM, Key, Erscheinungsdatum, Cover und mehr. Unterstützte Formate: MP3, FLAC, AIFF,
WAV, M4A/AAC und OGG. Dateien oder ganze Ordner in das Fenster ziehen, Felder und Plattformen wählen, "Taggen" drücken.

> **Wichtig: Erstelle vor dem ersten Lauf ein Backup deiner Musik!**
> Auto-Tagger schreibt die Tags direkt in die Originaldateien. Es gibt keine automatischen Sicherungskopien;
> "Rückgängig" gilt nur für die letzte Speicherung und nur bis zum Beenden der App. Arbeite zuerst mit Kopien einiger Tracks, bevor du deine ganze Bibliothek taggst.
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

## Prüfen, Speichern, Rückgängig

Ein Tagging-Lauf schreibt nichts in deine Dateien. Er erzeugt nur Vorschläge, die du im Prüfbereich siehst
(alter Wert, neuer Wert, Cover-Vorschau). Erst wenn du speicherst, wird geschrieben.

- **Prüfen:** Vorschläge einzeln annehmen, ändern oder verwerfen. Nicht gespeicherte Änderungen bleiben als
  "ausstehend" markiert; beim Schließen oder Beenden warnt die App vor ungespeicherten Änderungen.
- **Speichern:** `⌘S` speichert alle ausstehenden Änderungen, `⇧⌘S` nur die der ausgewählten Dateien. Pro Datei
  werden nur die ausstehenden Felder geschrieben, atomar über eine temporäre Kopie.
- **Verifizieren:** Nach dem Schreiben liest die App jede Datei neu ein und vergleicht jedes geschriebene Feld
  (das Cover Byte für Byte). Nur wenn alles übereinstimmt, steht "gespeichert ✓" da; sonst erscheint ein Fehler
  mit den abweichenden Feldern, und die Änderungen bleiben ausstehend.
- **Rückgängig:** `⌥⌘Z` stellt genau die Felder wieder her, die die letzte Speicherung geschrieben hat; vorher
  leere Felder werden wieder entfernt. Es gibt nur diese eine Ebene, sie gilt nur bis zum Beenden der App und
  verfällt, sobald erneut gespeichert wird. Danach sind die Vorschläge wieder ausstehend.
- **Cover-Werkzeuge:** Im Cover-Menü (Werkzeugleiste, Kontextmenü, Prüfbereich) lässt sich ein eigenes Bild
  wählen, das Cover entfernen oder neu von der Plattform holen. Auch das sind nur Vorschläge, bis du speicherst. Nicht dekodierbare Bilder werden mit Meldung abgelehnt; große Bilder werden
  unverändert übernommen (keine stille Neukomprimierung).

### Ende-zu-Ende-Test per Kommandozeile

`tagger-cli tag` durchläuft denselben Ablauf ohne Oberfläche: Vorschläge holen, speichern, zurücklesen. Mit
`--undo` wird danach sofort rückgängig gemacht und geprüft, ob die Tags exakt dem Zustand vor dem Speichern
entsprechen (`UNDO OK` bzw. `UNDO MISMATCH`). Der Exit-Code ist nur bei lauter erfolgreichen Schritten 0; braucht eine Datei keine Änderung (kein Vorschlag),
endet der Befehl mit 1.

```sh
# Immer mit Kopien arbeiten, nie mit Originalen:
mkdir -p /tmp/tagtest && cp "Fisher - Losing It.mp3" "Fisher - Losing It.flac" /tmp/tagtest/
swift run tagger-cli tag --undo /tmp/tagtest/*
```

Der Dateiname ("Artist - Titel") dient als Suchanfrage, wenn die Datei noch keine Tags hat. Discogs und Spotify
werden nur genutzt, wenn `DISCOGS_TOKEN` bzw. `SPOTIFY_CLIENT_ID` und `SPOTIFY_SECRET` gesetzt sind.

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
