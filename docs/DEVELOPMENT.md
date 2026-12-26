# Development

*[Deutsch](DEVELOPMENT.de.md)*

## Commands

| | |
|---|---|
| `scripts/test.sh` | Runs all tests. `scripts/test.sh --filter SecondCopy` runs some of them. |
| `scripts/build-app.sh` | Creates `dist/Rawkive.app`. Options are at the top of the file. |
| `scripts/check-private.sh` | Looks for paths, keys and addresses that must not become public. |

Xcode opens `Package.swift` and can edit, build and test. Use `scripts/build-app.sh` to run the app, because only the finished app has its icon, fonts and permissions.

## Run a test version

Quit your installed Rawkive first. Then start the new one with settings of its own, so your templates and history stay untouched:

```bash
RAWKIVE_DATA=/tmp/rawkive-test dist/Rawkive.app/Contents/MacOS/Rawkive
```

`/tmp/rawkive-test` then holds `settings.json`, `profiles.json` and `history.json`. Delete the folder to start over. `-language en` or `-language de` switches the language.

## Test without a card

A disk image behaves like a card:

```bash
hdiutil create -size 200m -fs ExFAT -volname TESTCARD testcard.dmg
hdiutil attach testcard.dmg
mkdir -p /Volumes/TESTCARD/DCIM/100TEST
cp some-photos/* /Volumes/TESTCARD/DCIM/100TEST/
hdiutil detach /Volumes/TESTCARD
hdiutil attach testcard.dmg     # now Rawkive sees a new card
```

A second image works as the drive for the second copy. Detach it during an import to see what happens when a drive fails.

## How it is built

`Sources/RawkiveCore` holds everything that touches files. It knows nothing about the interface. `Sources/Rawkive` is the interface in SwiftUI, with a little AppKit for windows and the menu bar.

What happens during an import:

| Step | File |
|---|---|
| 1. Read the card, recognize the device, group files that belong together | `CardScanner.swift`, `FileTypes.swift` |
| 2. Find out what is already there | `KnownCopies.swift` |
| 3. Decide on a folder and name for every file | `PathPlanner.swift`, `FolderTree.swift`, `NameTemplate.swift`, `Numbering.swift` |
| 4. Copy, read back, compare | `CopyEngine.swift`, `FileIO.swift` |
| 5. Delete originals, if wanted | `CardCleaner.swift` |

`CardSession.swift` connects these steps with the screen, one session per card. `AppModel.swift` holds all sessions, templates and the history. `Profile.swift` is a template. `SharedConfig.swift` and `ConfigSync.swift` keep several Macs in step.

## Rules that protect recordings

- A copy is written under a hidden name and gets its real one only after the comparison. A name that is taken is never replaced.
- Reading back bypasses the memory cache, so the drive itself is checked.
- `CardCleaner` deletes only with a `VerifiedPair`. That is the proof that original and copies had the same contents. Right before deleting, it checks that nothing has changed since.
- Every error ends up in the result. An import with errors never deletes anything.

## Common changes

**A file type:** add the extension in `FileTypes.swift`.

**A camera or card layout:** `looksLikeCameraCard` in `CardScanner.swift` decides whether a drive is a card, `detectDevice` which device it is from. Add a test to the suite `Scanning` with the folders and names of the card. Empty files are enough.

**A setting of a template:** add it to `Profile` with a default value, to `CodingKeys` and to `init(from:)`. Older files then stay readable. If it can put recordings at risk, add it to `SharedConfig.risks`, too.

**A text:** write it as `L("English", "Deutsch")` right where it is used.
