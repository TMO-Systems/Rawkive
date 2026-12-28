<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/rawkive-logo-dunkel.svg">
    <img src="assets/rawkive-logo-hell.svg" alt="Rawkive" width="300">
  </picture>
</p>

<p align="center"><b>Card 2 Project.</b> A free Mac app that copies memory cards into your projects and checks every copy.</p>

<p align="center">
  <a href="https://github.com/TMO-Systems/Rawkive/releases/latest">Download</a> ·
  <a href="CHANGELOG.md">What's new</a> ·
  <a href="https://github.com/TMO-Systems/Rawkive/issues/new/choose">Report a problem</a> ·
  <a href="README.de.md">Deutsch</a>
</p>

<p align="center">
  <a href="https://github.com/TMO-Systems/Rawkive/actions/workflows/test.yml"><img src="https://github.com/TMO-Systems/Rawkive/actions/workflows/test.yml/badge.svg?branch=main" alt="Tests"></a>
  <a href="https://github.com/TMO-Systems/Rawkive/releases/latest"><img src="https://img.shields.io/github/v/release/TMO-Systems/Rawkive?color=FF4A1C" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-17181A" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-17181A" alt="License: GPL-3.0"></a>
</p>

> [!IMPORTANT]
> Rawkive is still in development and has not been tested with many cameras and cards yet. Start with a card whose recordings you have already saved elsewhere.

![A card is ready to import](docs/import.png)

- [Features](#features)
- [Install](#install)
- [How to use it](#how-to-use-it)
- [Supported devices and files](#supported-devices-and-files)
- [Questions](#questions)
- [Privacy](#privacy)
- [Build it yourself](#build-it-yourself)
- [Contributing](#contributing)
- [License](#license)

## Features

**Safe copies**
- Reads every copy back from the drive and compares it by SHA-256. Existing files are never replaced.
- Any number of backup places, each checked as well. The main place comes first, then you can take the card out.
- Reads for backups from the card or from the main place, whichever is faster, and goes on with the other one if a drive fails.
- Remembers the checksums. A card is recognized even if its copies were renamed or are only in the cloud. Rawkive never downloads anything by itself.
- Deletes originals only if you want it, and only with verified copies on another drive. Off by default. Copies that are only in the cloud count only if you allow it.
- Compares a card with folders of your choice by content, so renamed files are found too.

**Your order**
- Sorts by project, date, camera and file type. You build the folders as a tree, with placeholders and numbers that count up by themselves.
- Sends certain file types, devices or cards to folders of their own.
- Every setting can be changed for a single import.

**Less work**
- Recognizes the device and loads the matching template.
- Skips what is already there.
- Keeps together what belongs together: RAW + JPG, flight data, previews and both lenses of a 360° recording.
- Leaves out the thumbnails or preview videos of the camera if you like.
- Takes several cards one after the other and waits in the background if you like.
- Hands the finished project over to Lightroom Classic, in the order of your folders.
- Shares templates between your Macs through one file, for example in a cloud drive.

| Choose folders per template | Everything verified |
|---|---|
| ![Template with a folder tree](docs/template.png) | ![Finished import](docs/result.png) |

## Install

You need macOS 14 or later, on Apple silicon or Intel.

1. Download `Rawkive-….zip` from the [latest release](https://github.com/TMO-Systems/Rawkive/releases/latest), open it and move Rawkive to Applications.
2. Open Rawkive. macOS says it cannot check the app. Click **Done**, not **Move to Trash**.
3. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. Confirm with your password and **Open**.

> [!NOTE]
> Steps 2 and 3 are needed once, because Rawkive is not notarized by Apple yet. Download it only from this page.

After that, Rawkive updates itself. macOS may ask again for access to memory cards after an update.

**Uninstall:** switch off **Start at login** in the settings, quit Rawkive and move it to the trash. To remove templates and history too, delete `~/Library/Application Support/Rawkive`. If you use Lightroom Classic, remove its plug-in in the settings of Rawkive first.

## How to use it

1. **Insert a card.** A small window opens at the top of the screen. You can also use the large one.
2. **Name the project,** or pick one that exists. Check the template and the location.
3. **Import.** Rawkive copies, checks and shows the result. Eject the card, or let Rawkive do it.

Set up your folders under **Templates**. What Rawkive does when you insert a card is up to you: **Settings → When a card is inserted**.

> [!WARNING]
> Files deleted from a card cannot be brought back, and one copy is not a backup. Add a backup place on another drive in the template. Rawkive then deletes only after every copy is verified. The software comes without any warranty.

## Supported devices and files

| | |
|---|---|
| **Devices** | Cameras, cinema cameras, DJI drones, GoPro, Insta360 and other 360° cameras, audio recorders |
| **Photos** | JPG, HEIC, HIF, PNG, TIFF, AVIF and RAW from the common makers, such as ARW, CR2, CR3, DNG, NEF, ORF, RAF, RW2 |
| **Video** | MP4, MOV, MXF, MTS, AVI, MKV, BRAW, R3D, CRM and more |
| **360°** | INSV, INSP, OSV, 360 |
| **Audio** | WAV, MP3, M4A, AAC, AIFF, FLAC |
| **Companions** | XMP, XML, SRT, GPX, LRF, LRV, THM, AAE |

You can add more extensions in the settings. The full list is in [FileTypes.swift](Sources/RawkiveCore/FileTypes.swift).

## Questions

**Rawkive does not see my camera.**
It has to show up as a drive in Finder. If it does not, use a card reader.

**My recordings have the same names again after I formatted the card. Are they skipped?**
No. Size, time and samples of the contents all have to match. For files that are only in the cloud, the contents cannot be compared. Rawkive says so and keeps their originals, unless you allow deleting them in the template or for one import.

**What happens to files Rawkive does not know?**
They stay on the card and are never deleted. Rawkive tells you how many there are. It says nothing about small files that cameras make for themselves, such as DAT, BIN, LOG or TXT.

**How do I get a project into Lightroom Classic?**
Choose Lightroom Classic next to the import or in the template, or click it in the result.
Photos and videos appear in the open catalog, with one collection per folder. The files stay where they are. This needs a small plug-in, and Rawkive asks before it adds it.

**Rawkive quits when I close the window. Why?**
It normally keeps running and waits for cards. Some utilities quit every app when its last window closes, for example “Auto Quit” in Vorssaint. Add Rawkive to the exceptions there.

**Can Rawkive wait without being visible?**
Yes. Under **Settings → In the background** you choose the menu bar, the Dock, both or neither. **Start hidden** opens it without a window.

**Rawkive is hidden. How do I open it?**
Start it again from Spotlight or the Applications folder.

**Can I use it for paid work?**
Yes, without any cost.

**Something does not work.**
Leave the card connected, open **Settings → Help → Show Diagnostics** and click **Report on GitHub**. Paste the report into the form. It holds versions and counts, but no names or paths. You need a free GitHub account.

## Privacy

Rawkive collects nothing. It contacts GitHub to look for updates, which you can turn off, and nothing else.

## Build it yourself

You need macOS 14 or later and Xcode or its Command Line Tools with Swift 6. No Apple developer account.

```bash
git clone https://github.com/TMO-Systems/Rawkive.git
cd Rawkive
scripts/test.sh        # runs the tests
scripts/build-app.sh   # creates dist/Rawkive.app
open dist/Rawkive.app
```

`scripts/build-app.sh` does everything the finished app needs: icon, fonts, translations and signature. To work in Xcode, open `Package.swift`.

If you already use Rawkive, this build works with your real templates. [Start it with settings of its own](docs/DEVELOPMENT.md#run-a-test-version) instead.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is built, how to test without a real card and how to add a camera or a file type.

## Contributing

Bug reports, ideas and code are welcome, in English or German.

- Found a bug or missing something? [Open an issue](https://github.com/TMO-Systems/Rawkive/issues/new/choose).
- Want to change something? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it [privately](SECURITY.md).

## License

Copyright © 2026 TMO Systems. [GPL-3.0](LICENSE): you may use, change and share Rawkive. If you share a changed version, its source code has to stay open.

Rawkive uses [Sparkle](https://sparkle-project.org) for updates (MIT) and the font [Lexend](https://github.com/googlefonts/lexend) ([SIL OFL 1.1](assets/fonts/LICENSE-Lexend.txt)).
