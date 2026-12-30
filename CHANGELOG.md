# Changelog

What changes for users. Dates are year-month-day.

## 0.22.0 (2026-12-30)

- Import only a part of a card: certain days, the newest day, today, or only recordings that were protected in the camera. Templates can have a default, and every import can change it
- Templates can leave a card as it is at the main place, with the same folders and names. Every card gets a folder of its own if you like
- Backups with the folders of the card now include the small files the camera makes for itself, so the copy is complete. This can be turned off in the template
- Originals that were protected in the camera stay on the card, together with the files that belong to them. If you want them deleted, too, you can switch that on in a template or for one import. Rawkive then warns before every such import, unless you turn the warning off
- Macs that share a config file all need this version, older ones no longer read it
- Text next to a button is centered in the settings and the setup guide
- The hand-over to Lightroom Classic is gone. Importing the project folder in Lightroom is quicker and offers more. Templates stay, and Rawkive removes its plug-in by itself

## 0.21.3 (2026-12-28)

- Templates have a visible button to delete them. A right-click on a template works, too
- Choose where Rawkive is visible while no window is open: menu bar, Dock, both or nowhere. It keeps waiting for cards
- Start hidden: opening Rawkive shows no window, opening it again does

## 0.21.2 (2026-12-28)

- Files without a folder of their own, such as the clip list of a Sony card, now go into the project and no longer beside it
- Thumbnails and preview videos have a switch each
- Thumbnails from DJI cards stay with their recording
- New app icon, the same symbol as in the window
- No longer opens projects in DaVinci Resolve. Add the project folder there yourself with **Import Media Folder** on the Cut page, which keeps the subfolders

## 0.21.1 (2026-12-28)

First version to try out. Please start with a card whose recordings you have already saved elsewhere, and leave **Delete originals** off until you trust the result.

- Detects cards from cameras, drones, 360° cameras, action cams, cinema cameras and audio recorders, and loads the matching template
- Copies into a new or existing project, checks every copy by SHA-256 and never replaces a file
- Any number of backup places, with the folders of the project or of the card. The main place comes first, or all are filled at the same time
- Backups are read from the faster source and go on with the other one if the card or a drive fails
- Remembers checksums, so a card is recognized even if its copies were renamed or are only in the cloud
- Folders as a tree with placeholders, own places per file type, device or card, renaming
- Skips what is already there, by size, time and samples of the contents
- Optionally deletes originals, but only with verified copies. If you allow it, copies that are only in the cloud count as well
- Several cards one after the other
- Opens the finished project in DaVinci Resolve or Lightroom Classic, with photos and videos in the same order as your folders
- Small window at the top of the screen, runs in the background if you like
- Templates and settings in one file for several Macs
- English and German
