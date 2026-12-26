# Entwicklung

*[English](DEVELOPMENT.md)*

## Befehle

| | |
|---|---|
| `scripts/test.sh` | Führt alle Tests aus. `scripts/test.sh --filter SecondCopy` nur einen Teil. |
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

Ein zweites Abbild dient als Laufwerk für die zweite Kopie. Wirf es während eines Imports aus, um den Ausfall eines Laufwerks zu testen.

## Aufbau

In `Sources/RawkiveCore` steckt alles, was Dateien anfasst. Dieser Teil weiß nichts von der Oberfläche. `Sources/Rawkive` ist die Oberfläche in SwiftUI, mit etwas AppKit für Fenster und Menüleiste.

Das passiert bei einem Import:

| Schritt | Datei |
|---|---|
| 1. Karte lesen, Gerät erkennen, Zusammengehöriges gruppieren | `CardScanner.swift`, `FileTypes.swift` |
| 2. Feststellen, was schon da ist | `KnownCopies.swift` |
| 3. Ordner und Namen für jede Datei festlegen | `PathPlanner.swift`, `FolderTree.swift`, `NameTemplate.swift`, `Numbering.swift` |
| 4. Kopieren, zurücklesen, vergleichen | `CopyEngine.swift`, `FileIO.swift` |
| 5. Auf Wunsch Originale löschen | `CardCleaner.swift` |

`CardSession.swift` verbindet diese Schritte mit der Anzeige, eine Sitzung je Karte. `AppModel.swift` hält alle Sitzungen, die Vorlagen und den Verlauf. `Profile.swift` ist eine Vorlage. `SharedConfig.swift` und `ConfigSync.swift` gleichen mehrere Macs ab.

## Regeln, die Aufnahmen schützen

- Eine Kopie entsteht unter einem versteckten Namen und bekommt ihren richtigen erst nach dem Vergleich. Ein vergebener Name wird nie ersetzt.
- Das Zurücklesen umgeht den Zwischenspeicher, geprüft wird also das Laufwerk selbst.
- `CardCleaner` löscht nur mit einem `VerifiedPair`. Das ist der Beweis, dass Original und Kopien denselben Inhalt hatten. Direkt vor dem Löschen prüft er, dass sich seitdem nichts geändert hat.
- Jeder Fehler steht im Ergebnis. Ein Import mit Fehlern löscht nie etwas.

## Häufige Änderungen

**Ein Dateityp:** Endung in `FileTypes.swift` ergänzen.

**Eine Kamera oder ein Kartenaufbau:** `looksLikeCameraCard` in `CardScanner.swift` entscheidet, ob ein Laufwerk eine Karte ist, `detectDevice`, von welchem Gerät sie stammt. Ergänze in der Gruppe `Scanning` einen Test mit den Ordnern und Namen der Karte. Leere Dateien reichen.

**Eine Einstellung der Vorlage:** in `Profile` mit einem Standardwert ergänzen, dazu in `CodingKeys` und `init(from:)`. Ältere Dateien bleiben so lesbar. Kann sie Aufnahmen gefährden, gehört sie auch in `SharedConfig.risks`.

**Ein Text:** als `L("English", "Deutsch")` direkt dort, wo er gebraucht wird.
