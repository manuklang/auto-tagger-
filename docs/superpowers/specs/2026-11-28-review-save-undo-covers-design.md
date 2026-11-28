# Prüfen, Speichern, Rückgängig und Cover-Werkzeuge – Design

Stand: 2026-11-28 · Ergänzt `2026-11-20-dj-autotagger-design.md`

## Absicht

Der Nutzer will die Kontrolle behalten, bevor etwas in seine Musikdateien geschrieben wird. Er will sich außerdem
darauf verlassen können, dass Gespeichertes wirklich in der Datei steht und sich der letzte Speichervorgang
zurücknehmen lässt. Dazu kommt das Bearbeiten von Covern für viele Dateien auf einmal, zum Beispiel für alle Tracks einer EP.

## Entscheidungen des Nutzers

- **Erst prüfen, dann speichern.** „Taggen“ sammelt nur Vorschläge. Erst der Knopf „Speichern“ schreibt in die Dateien.
- **Rückgängig gilt nur für den letzten Speichervorgang** und nur, solange die App offen ist.
- **Cover-Werkzeuge für markierte Dateien:** ein Bild auf alle setzen, Cover entfernen, Cover neu von der Plattform holen.
- **Bug fixen:** Bei M4A soll ein neues Cover das alte ersetzen statt angehängt zu werden.
- **„Ganz genau prüfen, dass die Tags wirklich geschrieben werden.“**

## Ziele

1. **Vorschläge statt Schreiben.** Der Auto-Tagger liefert pro Datei einen Vorschlag: die neuen Werte und die Felder,
   die sich ändern würden. Diese Felder ergeben sich wie bisher aus Feldauswahl, „nur leere füllen“ und der Cover-Regel.
   An der Datei ändert sich dabei nichts.
2. **Prüfansicht.** Für die ausgewählte Datei zeigt die App jedes geänderte Feld als „alt → neu“, mit einem Haken
   zum Übernehmen und einem editierbaren Textfeld. Das Cover erscheint als „alt → neu“-Vorschau. In der Tabelle zeigt
   eine Spalte „Änderungen“ die Anzahl der offenen Änderungen pro Datei. Markierte Dateien lassen sich auf einmal verwerfen.
3. **Speichern** schreibt alle offenen Änderungen aller Dateien, oder nur die der markierten über „Auswahl speichern“.
   Pro Datei geschieht das atomar wie bisher (Kopie → schreiben → austauschen).
4. **Prüfen nach dem Schreiben.** Nach jedem Schreiben liest die App die Datei frisch ein und vergleicht jedes
   geschriebene Feld. Das Cover vergleicht sie Byte für Byte. Ergebnis pro Datei: „gespeichert ✓“ oder
   „Prüfung fehlgeschlagen: <Felder>“ (rot). Zahlenfelder werden normalisiert verglichen: TagLib liest zum Beispiel
   „124.00“ als „124“ und „3/12“ bleibt „3/12“. Datumswerte werden auf das Format verglichen, das TagLib zurückgibt.
5. **Rückgängig (letzter Speichervorgang).** Vor dem Speichern merkt sich die App pro Datei die alten Werte genau der
   Felder, die sie schreibt, inklusive Cover-Bytes und „Feld war leer“. „Rückgängig“ schreibt diese alten Werte
   zurück; leere Felder werden wieder entfernt. Auch das wird gegengeprüft. Der Zustand liegt nur im Speicher. Nach dem
   Rückgängigmachen sind die Vorschläge wieder offen, sodass man nachbessern und erneut speichern kann.
6. **Cover-Werkzeuge** wirken auf die markierten Zeilen und erzeugen offene Änderungen. Gespeichert wird erst mit „Speichern“.
   - „Bild wählen …“ oder ein Bild auf die markierten Zeilen ziehen: Das Bild wird zum vorgeschlagenen Cover aller
     markierten Dateien. Es muss ein dekodierbares Bild sein (JPEG oder PNG), sonst erscheint eine Fehlermeldung.
   - „Cover entfernen“: Das vorgeschlagene Cover ist „keins“, das Front-Cover wird gelöscht.
   - „Cover neu von Plattform holen“: Für die markierten Dateien läuft der Tagger nur mit dem Feld Cover und ohne die
     Größenregel. Die Plattform-Reihenfolge bleibt; das Cover des Treffers wird vorgeschlagen.
7. **M4A-Cover-Fix.** MP4-Bilder haben keinen Bildtyp. Ein Bild ohne Bildtyp gilt deshalb als Front-Cover: Beim Setzen
   wird es ersetzt, beim Lesen bevorzugt. Ein Test für M4A kommt hinzu.
8. **Echter Schreibtest.** `tagger-cli` bekommt den Befehl `tag <dateien…>`. Er nutzt denselben Ablauf wie die App:
   Vorschlag, speichern, gegenprüfen, Rückgängig und wieder gegenprüfen, über die echten Plattformen. Damit wird vor der
   Übergabe auf Kopien in allen fünf Formaten live getestet.

## Nicht-Ziele

- Rückgängig über mehrere Schritte oder über einen Neustart hinaus.
- Ein vollständiger freier Tag-Editor für Dateien ohne Vorschlag. Von Hand ändern lassen sich nur Felder, für die es einen
  Vorschlag gibt, plus die Cover-Werkzeuge.
- Cover aus einer Datei exportieren.

## Anti-Ziele

- Etwas in eine Datei schreiben, ohne dass der Nutzer „Speichern“ gedrückt hat.
- „gespeichert ✓“ anzeigen, obwohl die gegengeprüften Werte nicht stimmen.
- Rückgängig, das andere Felder anfasst als die beim Speichern geschriebenen.

## Aufbau (für den Builder)

- **TaggerCore**
  - `TagProposal { file; found: TrackTags; fields: Set<TagField>; platform: PlatformID? }`
  - Die Engine liefert `TaggingEvent` mit `proposal: TagProposal?` statt zu schreiben. `TaggingOptions` bekommt
    `ignoreCoverSizeRule` für „Cover neu holen“. Die bestehende Merge- und Bereinigungslogik bleibt und erzeugt den Vorschlag.
  - `TagWriter`, neu und testbar ohne UI:
    - `save(_ changes: [FileChange]) async -> [SaveResult]` mit `FileChange { file; values: TrackTags; fields: Set<TagField> }`.
      Nimmt die Undo-Momentaufnahme, schreibt atomar, liest gegen und vergleicht.
    - `undoLast() async -> [SaveResult]`
    - `SaveResult { file; status: .saved | .verifyFailed([TagField]) | .failed(String) }`
  - Vergleichsregeln für die Gegenprüfung in einer Funktion, mit Unit-Tests pro Formatbesonderheit.
- **CTagLib:** Die M4A-Bildtyp-Regel.
- **TaggerApp**
  - `LibraryModel` hält pro Zeile `pending: (values, fields)?`, den Status, die Undo-Verfügbarkeit und
    `selection: Set<URL>`.
  - Inspector mit zwei Bereichen: „Änderungen“ (ausgewählte Datei) und „Optionen“ (wie bisher).
  - Toolbar:
    - „Taggen“ (prominent, wenn noch nichts offen ist)
    - „Speichern“ (prominent, sobald Änderungen offen sind; es sind nie zwei gleichzeitig getönt)
    - „Rückgängig“
    - Menü „Cover“ mit den drei Werkzeugen
  - Menübefehle mit Tastenkürzeln: ⌘S Speichern, ⌘Z Rückgängig (letzter Speichervorgang).
  - Tabellen-Status: wartet, läuft, Vorschlag (n), nicht gefunden, gespeichert ✓, Prüfung fehlgeschlagen, Fehler.
  - Beim Schließen des Fensters mit offenen Änderungen fragt die App nach.

## Tests

- Engine: Es wird nie geschrieben. Die Datei ist nach einem Lauf byte-identisch, und der Vorschlag enthält die erwarteten Felder.
- TagWriter, über alle fünf Formate:
  - speichern und gegenprüfen
  - absichtlich falscher Wert, zum Beispiel BPM „abc“ (wird bereinigt) oder ein Feld, das TagLib verwirft → `.verifyFailed`
  - Rückgängig stellt exakt den alten Zustand her, auch bei vorher leeren Feldern und beim Cover
  - Rückgängig fasst andere Felder nicht an
- M4A: Ein zweites Cover ersetzt das erste.
- Live: `tagger-cli tag` auf Kopien („Fisher - Losing It“ als MP3, FLAC, M4A, AIFF, WAV) bis „gespeichert ✓“, dann
  Rückgängig bis zum Ausgangszustand.
