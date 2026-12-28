<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/rawkive-logo-dunkel.svg">
    <img src="assets/rawkive-logo-hell.svg" alt="Rawkive" width="300">
  </picture>
</p>

<p align="center"><b>Card 2 Project.</b> Eine kostenlose Mac-App, die Speicherkarten in deine Projekte kopiert und jede Kopie prüft.</p>

<p align="center">
  <a href="https://github.com/TMO-Systems/Rawkive/releases/latest">Herunterladen</a> ·
  <a href="CHANGELOG.md">Neuerungen</a> ·
  <a href="https://github.com/TMO-Systems/Rawkive/issues/new/choose">Problem melden</a> ·
  <a href="README.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/TMO-Systems/Rawkive/actions/workflows/test.yml"><img src="https://github.com/TMO-Systems/Rawkive/actions/workflows/test.yml/badge.svg?branch=main" alt="Tests"></a>
  <a href="https://github.com/TMO-Systems/Rawkive/releases/latest"><img src="https://img.shields.io/github/v/release/TMO-Systems/Rawkive?color=FF4A1C" alt="Neueste Version"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-17181A" alt="macOS 14 oder neuer">
  <a href="LICENSE"><img src="https://img.shields.io/badge/Lizenz-GPL--3.0-17181A" alt="Lizenz: GPL-3.0"></a>
</p>

> [!IMPORTANT]
> Rawkive ist noch in Entwicklung und mit vielen Kameras und Karten noch nicht getestet. Fang mit einer Karte an, deren Aufnahmen du schon woanders gesichert hast.

![Eine Karte ist bereit zum Import](docs/import-de.png)

- [Funktionen](#funktionen)
- [Installieren](#installieren)
- [So benutzt du Rawkive](#so-benutzt-du-rawkive)
- [Geräte und Dateien](#geräte-und-dateien)
- [Häufige Fragen](#häufige-fragen)
- [Datenschutz](#datenschutz)
- [Selbst bauen](#selbst-bauen)
- [Mitmachen](#mitmachen)
- [Lizenz](#lizenz)

## Funktionen

**Sichere Kopien**
- Liest jede Kopie vom Laufwerk zurück und vergleicht sie per SHA-256. Vorhandene Dateien werden nie ersetzt.
- Beliebig viele Backup-Orte, jeder wird genauso geprüft. Erst kommt der Hauptort, danach kannst du die Karte herausnehmen.
- Liest für Backups von der Karte oder vom Hauptort, je nachdem, was schneller ist. Fällt ein Laufwerk aus, geht es mit dem anderen weiter.
- Merkt sich die Prüfsummen. So wird eine Karte auch erkannt, wenn die Kopien umbenannt wurden oder nur in der Cloud liegen. Rawkive lädt nie von selbst etwas herunter.
- Löscht Originale nur, wenn du es willst, und nur mit geprüften Kopien auf einem anderen Laufwerk. Ab Werk aus. Kopien, die nur in der Cloud liegen, zählen nur, wenn du es erlaubst.
- Vergleicht eine Karte mit beliebigen Ordnern anhand des Inhalts und findet auch umbenannte Dateien.

**Deine Ordnung**
- Sortiert nach Projekt, Datum, Kamera und Dateityp. Die Ordner baust du als Baum, mit Platzhaltern und Nummern, die von selbst weiterzählen.
- Schickt Dateitypen, Geräte oder Karten an eigene Orte.
- Jede Einstellung lässt sich für einen einzelnen Import ändern.

**Weniger Arbeit**
- Erkennt das Gerät und lädt die passende Vorlage.
- Überspringt, was schon da ist.
- Hält zusammen, was zusammengehört: RAW + JPG, Flugdaten, Vorschauen und beide Linsen einer 360°-Aufnahme.
- Lässt auf Wunsch die Vorschaubilder oder Vorschauvideos der Kamera weg.
- Arbeitet mehrere Karten nacheinander ab und wartet auf Wunsch im Hintergrund.
- Übergibt das fertige Projekt an Lightroom Classic, so sortiert wie deine Ordner.
- Teilt Vorlagen über eine Datei mit deinen anderen Macs, zum Beispiel in der Cloud.

| Ordner je Vorlage festlegen | Alles geprüft |
|---|---|
| ![Vorlage mit Ordnerbaum](docs/template-de.png) | ![Fertiger Import](docs/result-de.png) |

## Installieren

Du brauchst macOS 14 oder neuer, auf Apple-Chip oder Intel.

1. `Rawkive-….zip` von der [neuesten Version](https://github.com/TMO-Systems/Rawkive/releases/latest) laden, öffnen und Rawkive in den Ordner „Programme“ ziehen.
2. Rawkive öffnen. macOS meldet, dass es die App nicht prüfen kann. Klicke auf **Fertig**, nicht auf **In den Papierkorb legen**.
3. **Systemeinstellungen → Datenschutz & Sicherheit** öffnen, nach unten scrollen und **Dennoch öffnen** klicken. Mit deinem Passwort und **Öffnen** bestätigen.

> [!NOTE]
> Die Schritte 2 und 3 sind einmal nötig, weil Rawkive noch nicht von Apple beglaubigt ist. Lade es nur von dieser Seite.

Danach aktualisiert sich Rawkive selbst. Nach einem Update kann macOS erneut nach dem Zugriff auf Speicherkarten fragen.

**Entfernen:** „Beim Anmelden starten“ in den Einstellungen ausschalten, Rawkive beenden und in den Papierkorb legen. Sollen auch Vorlagen und Verlauf weg, lösche `~/Library/Application Support/Rawkive`. Nutzt du Lightroom Classic, entferne vorher in den Einstellungen von Rawkive das Zusatzmodul.

## So benutzt du Rawkive

1. **Karte einstecken.** Oben am Bildschirm öffnet sich ein kleines Fenster. Das große kannst du genauso nehmen.
2. **Projekt benennen** oder ein vorhandenes wählen. Vorlage und Speicherort ansehen.
3. **Importieren.** Rawkive kopiert, prüft und zeigt das Ergebnis. Danach die Karte auswerfen, auf Wunsch macht Rawkive das.

Deine Ordner richtest du unter **Vorlagen** ein. Was beim Einstecken passiert, bestimmst du unter **Einstellungen → Wenn eine Karte eingesteckt wird**.

> [!WARNING]
> Gelöschte Dateien auf einer Karte lassen sich nicht zurückholen, und eine einzige Kopie ist kein Backup. Trage in der Vorlage einen Backup-Ort auf einem anderen Laufwerk ein. Rawkive löscht dann erst, wenn alle Kopien geprüft sind. Die Software kommt ohne Gewährleistung.

## Geräte und Dateien

| | |
|---|---|
| **Geräte** | Kameras, Kinokameras, DJI-Drohnen, GoPro, Insta360 und andere 360°-Kameras, Tonrekorder |
| **Fotos** | JPG, HEIC, HIF, PNG, TIFF, AVIF und RAW der üblichen Hersteller, etwa ARW, CR2, CR3, DNG, NEF, ORF, RAF, RW2 |
| **Video** | MP4, MOV, MXF, MTS, AVI, MKV, BRAW, R3D, CRM und weitere |
| **360°** | INSV, INSP, OSV, 360 |
| **Ton** | WAV, MP3, M4A, AAC, AIFF, FLAC |
| **Begleitdateien** | XMP, XML, SRT, GPX, LRF, LRV, THM, AAE |

Weitere Endungen ergänzt du in den Einstellungen. Die ganze Liste steht in [FileTypes.swift](Sources/RawkiveCore/FileTypes.swift).

## Häufige Fragen

**Rawkive sieht meine Kamera nicht.**
Sie muss im Finder als Laufwerk erscheinen. Tut sie das nicht, nimm einen Kartenleser.

**Nach dem Formatieren heißen meine Aufnahmen wieder gleich. Werden sie übersprungen?**
Nein. Größe, Zeit und Stichproben vom Inhalt müssen übereinstimmen. Liegt eine Datei nur in der Cloud, lässt sich ihr Inhalt nicht vergleichen. Rawkive sagt das dazu und behält ihr Original, außer du erlaubst das Löschen in der Vorlage oder für einen einzelnen Import.

**Was passiert mit Dateien, die Rawkive nicht kennt?**
Sie bleiben auf der Karte und werden nie gelöscht. Rawkive zeigt dir, wie viele es sind. Kleine Dateien, die Kameras für sich selbst anlegen, etwa DAT, BIN, LOG oder TXT, erwähnt es nicht.

**Wie kommt ein Projekt in Lightroom Classic?**
Wähle Lightroom Classic neben dem Import oder in der Vorlage, oder klicke es im Ergebnis an.
Fotos und Videos erscheinen im geöffneten Katalog, mit einer Sammlung je Ordner. Die Dateien bleiben, wo sie sind. Dafür braucht es ein kleines Zusatzmodul, und Rawkive fragt, bevor es das hinzufügt.

**Rawkive beendet sich, wenn ich das Fenster schließe. Warum?**
Eigentlich läuft es weiter und wartet auf Karten. Manche Hilfsprogramme beenden jede App, sobald ihr letztes Fenster zugeht, zum Beispiel „Auto Quit“ in Vorssaint. Nimm Rawkive dort aus.

**Kann Rawkive unsichtbar warten?**
Ja. Unter **Einstellungen → Im Hintergrund** wählst du Menüleiste, Dock, beides oder keins davon. **Versteckt starten** öffnet es ohne Fenster.

**Rawkive ist unsichtbar. Wie öffne ich es?**
Starte es noch einmal über Spotlight oder den Programme-Ordner.

**Darf ich es für bezahlte Arbeit nutzen?**
Ja, kostenlos.

**Etwas klappt nicht.**
Lass die Karte stecken, öffne **Einstellungen → Hilfe → Diagnose zeigen** und klicke auf **Auf GitHub melden**. Füge den Text in das Formular ein und schreib gern auf Deutsch. Er enthält Versionen und Anzahlen, aber keine Namen oder Pfade. Du brauchst ein kostenloses Konto bei GitHub.

## Datenschutz

Rawkive sammelt nichts. Es fragt bei GitHub nach Updates, was du abschalten kannst, und verbindet sich sonst mit nichts.

## Selbst bauen

Du brauchst macOS 14 oder neuer und Xcode oder dessen Command Line Tools mit Swift 6. Ein Apple-Entwicklerkonto ist nicht nötig.

```bash
git clone https://github.com/TMO-Systems/Rawkive.git
cd Rawkive
scripts/test.sh        # führt die Tests aus
scripts/build-app.sh   # erstellt dist/Rawkive.app
open dist/Rawkive.app
```

`scripts/build-app.sh` erledigt alles, was die fertige App braucht: Symbol, Schriften, Übersetzungen und Signatur. Für die Arbeit in Xcode öffnest du `Package.swift`.

Benutzt du Rawkive schon, arbeitet diese Version mit deinen echten Vorlagen. [Starte sie besser mit eigenen Einstellungen](docs/DEVELOPMENT.de.md#testversion-starten).

Wie der Code aufgebaut ist, wie du ohne echte Karte testest und wie du eine Kamera oder einen Dateityp ergänzt, steht in [docs/DEVELOPMENT.de.md](docs/DEVELOPMENT.de.md).

## Mitmachen

Fehlermeldungen, Ideen und Code sind willkommen, auf Deutsch oder Englisch.

- Fehler gefunden oder fehlt etwas? [Meldung öffnen](https://github.com/TMO-Systems/Rawkive/issues/new/choose).
- Du willst etwas ändern? Lies zuerst [CONTRIBUTING.md](CONTRIBUTING.md) (Englisch).
- Sicherheitslücke gefunden? Bitte [vertraulich](SECURITY.md) melden.

## Lizenz

Copyright © 2026 TMO Systems. [GPL-3.0](LICENSE): Du darfst Rawkive nutzen, verändern und weitergeben. Gibst du eine veränderte Version weiter, muss ihr Quellcode offen bleiben.

Für Updates nutzt Rawkive [Sparkle](https://sparkle-project.org) (MIT), als Schrift [Lexend](https://github.com/googlefonts/lexend) ([SIL OFL 1.1](assets/fonts/LICENSE-Lexend.txt)).
