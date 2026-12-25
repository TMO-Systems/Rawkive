# Rawkive – Card 2 Project

*[Deutsche Fassung](README.de.md)*

A free macOS app that copies memory cards into your projects, checks every copy, and tidies up the card when you ask it to.

- **Knows your card.** Detects cameras, drones, 360° cameras and action cams, and loads the matching profile.
- **Checks every copy.** Each file is read back from the drive and compared by SHA-256. Existing files are never replaced.
- **Shows what is missing.** Compares a card with any folders by content, so renamed files are found too.
- **Tidies up safely.** Deletes from the card only what has an identical copy on another drive. Off by default.
- **Sorts your way.** One destination or many, by file type, device or card, with subfolders you define. Every setting can be changed for a single run.
- **Keeps things together.** RAW + JPG, flight data, previews and both lenses of a 360° recording are treated as one.

## Install

Requires macOS 14 or later.

1. Download the latest `Rawkive-….zip` from **Releases**, open it and move Rawkive to Applications.
2. Open Rawkive. macOS says it cannot check the app, because it is not notarized by Apple.
3. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

You do this once. Rawkive then updates itself. macOS may ask again for access to memory cards after an update.

## Supported files

Common photo, RAW, video and audio formats, plus DJI (`LRF`, `SRT`, `OSV`), Insta360 (`INSV`, `INSP`, `LRV`) and GoPro (`360`, `LRV`, `THM`). You can add more extensions in Settings. Unknown files are listed and never deleted.

Cameras must show up as a drive in Finder. Use a card reader if yours does not.

## Before you delete

Deleting from a card cannot be undone, and one copy is not a backup. Keep a second one. The software comes without any warranty, see the license.

## Privacy

Rawkive collects nothing. It contacts GitHub to look for updates, which you can turn off.

## Build it yourself

You need Xcode or its Command Line Tools with Swift 6.

```bash
scripts/test.sh
scripts/build-app.sh   # creates dist/Rawkive.app
```

`Sources/RawkiveCore` holds everything that touches files and is covered by tests. `Sources/Rawkive` is the interface. English and German texts sit next to each other in `L("English", "Deutsch")`.

### Publishing a version

Updates are signed with a Sparkle key. Create it once with `generate_keys`, store the public key as the repository variable `SPARKLE_PUBLIC_KEY` and the private key as the secret `SPARKLE_PRIVATE_KEY` in the environment `release`. Keep an offline copy: without it, installed apps cannot be updated. Then push a tag such as `v1.0.0`.

`SIGN_IDENTITY` in `scripts/build-app.sh` is ready for a Developer ID certificate.

## License

[GPL-3.0](LICENSE). Rawkive uses [Sparkle](https://sparkle-project.org) for updates (MIT).
