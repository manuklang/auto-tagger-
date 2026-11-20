# DJ Auto-Tagger für macOS – Design

Stand: 2026-11-20

## Absicht

Eine native Mac-App (Swift/SwiftUI) nach dem Vorbild von OneTagger, deren Kern der **Auto-Tagger** ist:
Musikdateien oder Ordner reinziehen, DJ-Plattformen auswählen, die App findet zu jedem Track die passenden
Metadaten und schreibt sie in die Datei-Tags. Zielgruppe: DJs, die eine saubere, einheitlich getaggte Sammlung
wollen (Genre, Key, BPM, Label, Cover usw.), ohne jeden Track von Hand nachzuschlagen.

## Ziele (v1)

- Dateien/Ordner per Drag & Drop oder Dateidialog laden (rekursiv), Formate: MP3, FLAC, AIFF, WAV, M4A/AAC, OGG.
- Tags bei allen gängigen DJ-Plattformen suchen:
  - ohne Account: **Beatport, Beatsource, Traxsource, Juno Download, Bandcamp, MusicBrainz, Deezer, iTunes**
  - mit eigenem Schlüssel: **Discogs** (Personal Token), **Spotify** (Client-ID + Secret)
- Plattformen einzeln an-/abschaltbar und **in der Priorität sortierbar**; die erste Plattform mit einem
  ausreichend guten Treffer gewinnt pro Track (wie OneTagger).
- Auswählbar, welche Felder geschrieben werden: Titel, Artist, Album, Albumartist, Remixer, Label, Genre, Style/
  Subgenre, BPM, Key, Erscheinungsdatum, Katalognummer, ISRC, Tracknummer, Cover, Publisher, Track-URL.
- Option „nur leere Felder füllen“ vs. „überschreiben“.
- Einstellbare Treffer-Strenge (Ähnlichkeitsschwelle) und optionaler Abgleich der Track-Länge.
- Live-Fortschritt pro Datei: gefunden (auf welcher Plattform) / nicht gefunden / Fehler; am Ende eine Übersicht.
- Schlüssel (Discogs, Spotify) sicher im macOS-Schlüsselbund gespeichert.

## Nicht-Ziele (v1)

- Quick Tag, Audio-Features (Energy, Danceability), Renamer, vollständiger Tag-Editor.
- Rekordbox-/Serato-/Traktor-Datenbank-Integration.
- App-Store-Veröffentlichung, Signierung/Notarisierung, Verteilung an andere Rechner.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es „funktioniert“)

- **Beschädigte Dateien oder verlorene Tags.** Schreiben muss verlustfrei sein; nicht angefasste Felder bleiben erhalten.
- **Falsche Treffer, die still geschrieben werden.** Lieber „nicht gefunden“ als ein falscher Release.
- Eine App, die beim Taggen von Tausenden Tracks einfriert oder die Plattformen so flutet, dass man gesperrt wird.

## Rahmenbedingungen

- Auf dem Mac gibt es nur die Command Line Tools (Swift 6.4), **kein Xcode**. Gebaut wird per Swift Package Manager,
  ein Skript verpackt das Ergebnis als `.app`.
- Homebrew ist vorhanden; TagLib wird per `brew install taglib` installiert.
- Mindestversion **macOS 26** (Liquid Glass). Vorhanden: macOS 27.3, SDK 27.2. APIs, die erst ab macOS 27 existieren,
  werden mit `if #available(macOS 27, *)` abgesichert.
- Viele Quellen haben keine offizielle API und werden über ihre Webseiten bzw. internen JSON-Endpunkte gelesen.
  Das kann jederzeit brechen; jede Plattform muss isoliert sein, damit ein Ausfall nicht die anderen betrifft.

## Ansätze (zum Schreiben der Tags)

1. **TagLib einbinden** – Standard-C++-Bibliothek, alle Formate inkl. Cover/Key/BPM. Abhängigkeit über Homebrew.
2. Eigener Tag-Schreiber in reinem Swift – keine Abhängigkeit, aber viel Aufwand und hohes Risiko, Dateien zu beschädigen.
3. Externes Tool (ffmpeg) aufrufen – langsam, schreibt Dateien komplett neu.

**Gewählt: 1 (TagLib)** – vom Nutzer bestätigt. Am zuverlässigsten, und das Anti-Ziel „keine beschädigten Dateien“ wiegt am schwersten.

## Aufbau (vom Builder so umzusetzen)

Swift Package mit drei Targets:

- **`CTagLib`** – dünner C++-Shim mit `extern "C"`-API über TagLib (Lesen/Schreiben der generischen Properties,
  Cover lesen/schreiben). Links gegen das Homebrew-TagLib (`pkg-config taglib`).
- **`TaggerCore`** (Library, ohne UI)
  - `AudioFile`: liest/schreibt Tags über `CTagLib`, Modell `TrackTags`.
  - `PlatformSource`-Protokoll: `search(query: TrackQuery) async throws -> [TrackCandidate]`, optional
    `details(for:)` für Felder, die erst auf der Detailseite stehen. Eine Implementierung pro Plattform.
  - `Matcher`: normalisiert Artist/Titel (Kleinschreibung, Akzente, „feat.“, „Original Mix“, Klammern) und
    bewertet Kandidaten (String-Ähnlichkeit + optional Dauer ±N Sekunden); Schwelle aus den Einstellungen.
  - `TaggingEngine`: arbeitet die Dateien mit begrenzter Parallelität ab, geht die Plattformen in Prioritäts-
    reihenfolge durch, schreibt die gewählten Felder und meldet Fortschritt über einen `AsyncStream`.
  - Pro Plattform eine Ratenbegrenzung, damit niemand gesperrt wird.
- **`TaggerApp`** (SwiftUI-Executable), Aufbau siehe „Oberfläche“; Plattformen
  (Checkbox + Drag-to-reorder), Feldauswahl und Optionen, Start/Stopp-Knopf; Einstellungsfenster für Schlüssel.

## Oberfläche: Liquid Glass (Wunsch des Nutzers)

Die UI orientiert sich an Apples Liquid-Glass-Design. Grundregel: **Glas nur für die schwebende Bedienebene**
(Seitenleiste, Toolbar, Knöpfe), **nie für Inhalte** (Dateiliste, Zeilen, Cover). Möglichst Systemkomponenten
verwenden, die Glas automatisch mitbringen, statt eigenes Glas nachzubauen.

```
┌──────────────────────────────────────────────────────────────────────┐
│ (●●●)   [+ Dateien]  [⟲]           Auto-Tagger         [▶ Taggen]   │  ← System-Toolbar (Glas)
├───────────────┬──────────────────────────────────────┬───────────────┤
│ PLATTFORMEN   │  Datei            Artist   Status    │ FELDER        │
│ ≡ ☑ Beatport  │  track01.flac     …        ✓ Beatport│ ☑ Genre  ☑ Key│
│ ≡ ☑ Traxsource│  track02.mp3      …        ✓ Discogs │ ☑ BPM ☑ Label │
│ ≡ ☑ Juno      │  track03.aiff     …        ✕ —       │ ☑ Cover …     │
│ ≡ ☐ Discogs 🔑│  track04.m4a      …        ◌ läuft   │ OPTIONEN      │
│ ≡ ☑ Bandcamp  │                                      │ Strenge ──●── │
│   …           │  (Drag & Drop-Fläche, wenn leer)     │ ☐ nur leere   │
│               │                                      │ Key: Camelot ▾│
│  Seitenleiste │        Inhalt (kein Glas)            │  Inspector    │
└───────────────┴──────────────────────────────────────┴───────────────┘
```

- **`NavigationSplitView`**: Die Seitenleiste mit den Plattformen bekommt das Glas vom System; Einträge per Drag
  sortierbar, Checkbox zum Aktivieren, Schlüssel-Symbol bei Plattformen, für die ein Token fehlt.
- **Inhalt**: `Table` mit den Dateien (Dateiname, Artist, Titel, Status, gefundene Plattform). Kein Glas, normaler
  Fensterhintergrund. Leerzustand: große Drop-Fläche mit Hinweis.
- **Inspector** (`.inspector`) rechts für Feldauswahl und Optionen; ein- und ausblendbar über die Toolbar.
- **Toolbar**: System-Toolbar-Items (automatisch Glas). Der Hauptknopf „Taggen“ bzw. während des Laufs „Stopp“ ist
  der einzige getönte Knopf (`.buttonStyle(.glassProminent)`), sekundäre Knöpfe `.glass` oder Standard.
- **Fortschritt**: schwebende Glas-Leiste unten über der Tabelle (eigenes `glassEffect` in einem
  `GlassEffectContainer`), zeigt „142 / 500 · 120 gefunden · 22 nicht gefunden“; erscheint beim Start, verschwindet
  am Ende mit einer Morph-Animation.
- Einstellungsfenster (`Settings`-Szene) für Discogs-Token und Spotify-Schlüssel, Standard-Formulare.
- Barrierefreiheit: Systemglas passt sich bei „Transparenz reduzieren“ selbst an; Text auf Glas nur `.primary`.

Suchanfrage pro Track: aus vorhandenen Tags (Artist + Titel); fehlen sie, aus dem Dateinamen
(`Artist - Titel.ext`).

Der Builder sollte sich am **öffentlichen Quellcode von OneTagger** (GitHub, GPL) orientieren, wie die einzelnen
Plattformen abgefragt werden – nur als Referenz für Endpunkte und Felder, kein Code übernehmen.

## Tests

- `TaggerCore` testbar ohne Netz: Matcher-Tests, Parser-Tests pro Plattform gegen gespeicherte Beispielantworten
  (Fixtures), Lese-/Schreib-Rundlauftest für jedes Format mit kleinen Testdateien.
- Ein manueller Live-Test pro Plattform (Skript/CLI-Befehl), weil sich Webseiten ändern.

## Calls, die ich (Claude) getroffen habe – bitte prüfen

- Erste gefundene Plattform in Prioritätsreihenfolge gewinnt; kein Zusammenführen von Feldern aus mehreren Quellen in v1.
- Standard: „nur leere Felder füllen“ ist **aus**, d. h. gewählte Felder werden überschrieben (wie bei OneTagger). Cover wird nur geschrieben, wenn keins vorhanden ist oder das neue größer ist.
- Key wird im Standard-Notationsformat der Plattform geschrieben (z. B. „A min“), optional umschaltbar auf Camelot („8A“).
- Genre-Tag: Beatport-Genre; Style/Subgenre in ein eigenes Feld (bei Discogs: Styles).
- Kein automatisches Backup der Dateien; stattdessen Warnhinweis beim ersten Start. (Alternative: optionales Backup-Verzeichnis.)
- macOS 26 als Mindestversion (wegen Liquid Glass).

## Offen für den Builder

- Konkrete Endpunkte/Parsing je Plattform, Parallelitäts- und Ratenwerte, genaue UI-Gestaltung.
