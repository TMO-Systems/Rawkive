# Entwicklung

*[English](DEVELOPMENT.md)*

## Befehle

| | |
|---|---|
| `scripts/test.sh` | Führt alle Tests aus. `scripts/test.sh --filter Backups` nur einen Teil. |
| `scripts/build-app.sh` | Erstellt `dist/Rawkive.app`. Die Optionen stehen oben in der Datei. |
| `scripts/check-private.sh` | Sucht nach Pfaden, Schlüsseln und Adressen, die nicht öffentlich werden dürfen. |

Xcode öffnet `Package.swift` und kann damit bearbeiten, bauen und testen. Zum Starten nimm `scripts/build-app.sh`, denn nur die fertige App hat Symbol, Schriften und Berechtigungen.

## Testversion starten

Beende zuerst dein installiertes Rawkive. Starte die neue Version dann mit eigenen Einstellungen, damit deine Vorlagen und dein Verlauf unberührt bleiben:

```bash
RAWKIVE_DATA=/tmp/rawkive-test dist/Rawkive.app/Contents/MacOS/Rawkive
```

In `/tmp/rawkive-test` liegen dann `settings.json`, `profiles.json` und `history.json`. Für einen Neuanfang löschst du den Ordner. `-language en` oder `-language de` wechselt die Sprache.

## Ohne Karte testen

Ein Festplattenabbild verhält sich wie eine Karte:

```bash
hdiutil create -size 200m -fs ExFAT -volname TESTCARD testcard.dmg
hdiutil attach testcard.dmg
mkdir -p /Volumes/TESTCARD/DCIM/100TEST
cp ein-paar-fotos/* /Volumes/TESTCARD/DCIM/100TEST/
hdiutil detach /Volumes/TESTCARD
hdiutil attach testcard.dmg     # jetzt sieht Rawkive eine neue Karte
```

Ein zweites Abbild dient als Laufwerk für ein Backup. Wirf es während eines Imports aus, um den Ausfall eines Laufwerks zu testen.

## Aufbau

In `Sources/RawkiveCore` steckt alles, was Dateien anfasst. Dieser Teil weiß nichts von der Oberfläche. `Sources/Rawkive` ist die Oberfläche in SwiftUI, mit etwas AppKit für Fenster und Menüleiste.

Das passiert bei einem Import:

| Schritt | Datei |
|---|---|
| 1. Karte lesen, Gerät erkennen, Zusammengehöriges gruppieren | `CardScanner.swift`, `FileTypes.swift` |
| 2. Feststellen, was schon da ist | `KnownCopies.swift`, `Fingerprint.swift` |
| 3. Ordner und Namen für jede Datei festlegen | `PathPlanner.swift`, `FolderTree.swift`, `NameTemplate.swift`, `Numbering.swift` |
| 4. Kopieren, zurücklesen, vergleichen | `CopyEngine.swift`, `FileIO.swift` |
| 5. Auf Wunsch Originale löschen | `CardCleaner.swift` |
| 6. Auf Wunsch das Projekt an eine andere App übergeben | `HandOff.swift`, `EditorBridge.swift`, `assets/lightroom` |

`CardSession.swift` verbindet diese Schritte mit der Anzeige, eine Sitzung je Karte. `AppModel.swift` hält alle Sitzungen, die Vorlagen und den Verlauf. `Profile.swift` ist eine Vorlage. `SharedConfig.swift` und `ConfigSync.swift` gleichen mehrere Macs ab.

## Regeln, die Aufnahmen schützen

- Eine Kopie entsteht unter einem versteckten Namen und bekommt ihren richtigen erst nach dem Vergleich. Ein vergebener Name wird nie ersetzt.
- Das Zurücklesen umgeht den Zwischenspeicher, geprüft wird also das Laufwerk selbst.
- Für jede Kopie zählt die Prüfsumme vom ersten Lesen der Karte. Auch ein Backup, das vom Hauptort kommt, wird damit verglichen.
- Eine Prüfsumme aus einem früheren Import sagt nur, dass eine Datei schon kopiert wurde. Allein erlaubt sie nie das Löschen. Nur mit `deleteInCloud` lässt `CloudTrust` sie für eine Kopie in der Cloud gelten.
- `CardCleaner` löscht nur mit einem `VerifiedPair`. Das ist der Beweis, dass Original und Kopien denselben Inhalt hatten. Direkt vor dem Löschen prüft er, dass sich seitdem nichts geändert hat.
- Jeder Fehler steht im Ergebnis. Ein Import mit Fehlern löscht nie etwas.

## Häufige Änderungen

**Ein Dateityp:** Endung in `FileTypes.swift` ergänzen, bei gängigen Typen auch in der Tabelle beider README-Dateien. Kann eine Karte nur diesen Typ enthalten, wie bei Tonrekordern und Kinokameras, gehört er auch in `telling` in `CardScanner.holdsOnlyRecordings`. Sonst öffnet sich für diese Karte kein Fenster.

**Eine Kamera oder ein Kartenaufbau:** `looksLikeCameraCard` in `CardScanner.swift` entscheidet, ob ein Laufwerk eine Karte ist, `detectDevice`, von welchem Gerät sie stammt. Dateien einer Aufnahme mit verschiedenen Namen, etwa Clip und Vorschau, verbindet `FileTypes.groupKey`.

Tests bauen die Karte mit `Sandbox.put` nach. Namen und Ordner reichen, außer das Modell steht in einer Datei. Was `scan` findet, gehört in die Gruppe `Scanning`. Ob das Laufwerk als Karte gilt, gehört in `recordersAndCinemaCardsAreRecognized`:

```swift
@Test func tascamRecorder() throws {
    let s = try Sandbox()
    try s.put("SOUND/TASCAM_0001.wav")
    #expect(CardScanner.looksLikeCameraCard(s.card))
    #expect(try CardScanner.scan(s.card).device == .recorder)
}
```

**Eine Einstellung der Vorlage:** in `Profile` mit einem Standardwert ergänzen, dazu in `CodingKeys` und `init(from:)`. Ältere Dateien bleiben so lesbar. Kann sie Aufnahmen gefährden, gehört sie auch in `SharedConfig.risks`.

Eine selbst gebaute Version aktualisiert sich nie und heißt 0.0.0. Warnungen über fehlende `.pcm`-Dateien beim Bauen sind harmlos.

**Ein Text:** als `L("English", "Deutsch")` direkt dort, wo er gebraucht wird.
