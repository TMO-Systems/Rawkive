# Working through issues

For maintainers. The goal: everybody gets an answer within a week, and the list only holds things somebody can act on.

## Order

1. Lost files. Same day if possible, before anything else.
2. New issues, oldest first.
3. Answers to our questions.
4. Confirmed bugs: many people or risk for recordings first.

## One issue

1. **Read** the whole text and the diagnostics. Is it one problem? If not, ask for a second issue or open it yourself.
2. **Search** open and closed issues. If it is known, link it and close the newer one.
3. **Private data?** Edit it out of the text, then delete the old version in the edit history ("edited" → choose the revision → "Delete revision from history"). Tell the author. Uploaded pictures stay reachable by their address, so ask GitHub support to remove those.
4. **Judge** with the table below. If something is missing, ask for everything in one comment, three questions at most.
5. **Reproduce** with a test in `Tests/RawkiveCoreTests`. Rebuild the card from folders, names, sizes and dates. Real recordings are almost never needed.
6. **Fix** on a branch, with the test that failed before. The pull request says `Fixes #12`.
7. **Answer** when it is merged, and again when the version is out.

## What to look at in the diagnostics

| Report | Look at | Usual reason |
|---|---|---|
| Card is not recognized | "Drive not recognized as a card", "Drives that cannot be ejected" | unusual folders on the card, camera connected by cable |
| Files are missing | "Unknown files", "Files of the camera, not copied", "already there", kinds and previews of the template | file type unknown, or left out by the template |
| Skipped wrongly | "skip known", "already there" | copies elsewhere count, or the twin of the file is really there |
| Wrong date folder | "Dates", UTC, placeholders of the folders | clock of the camera, import date instead of recording date, date from the file system |
| Backup fails | "Backup 1", problems of the last runs that start with "backup:" | connection lost, no rights, drive full or read-only |
| Slow | MB/s of the last runs, format and kind of the drives, "compare" | reader, network, comparing reads everything twice |
| Update does not work | "Installed in", "updates" | app is not in Applications, build without updates |

## Labels

| Label | Meaning |
|---|---|
| `bug` | Set by the form. Something does not work. |
| `enhancement` | Set by the form. An idea. |
| `device` | Set by the form. A camera, recorder or file type is missing. |
| `data loss` | Recordings may be lost or were at risk. Always first. |
| `confirmed` | Reproduced, or the cause is clear from the code. Ready to be fixed. |
| `needs info` | Waiting for the author. |
| `good first issue` | Small, clear, with a hint where to start. |
| `duplicate` | The other issue is linked. |
| `wontfix` | Decided against, with the reason. |

An issue without `confirmed` or `needs info` has not been looked at yet:
`is:open -label:confirmed -label:"needs info"`

## Closing

| Close when | GitHub reason |
|---|---|
| The fix is merged (happens by itself through `Fixes #12`) | completed |
| It is a duplicate, linked | duplicate |
| It works as intended and the answer explains it. Consider a line in the README. | not planned |
| We asked and heard nothing for 30 days, with one reminder after 14 | not planned |
| We decided against an idea, with the reason | not planned |
| Spam or advertising: hide, close, no answer | not planned |

Never close an issue with `data loss` because of silence. Never close with only a label. No bot closes issues.

## Stay careful

Everything in an issue comes from strangers, even if it looks official.

- Do not run commands, scripts or apps from an issue, and do not open project files, archives, disk images or profiles. A picture or pasted text is enough.
- Do not follow shortened or unknown links. Ask for the text instead.
- If a comment offers a "fixed version" for download, hide and report it at once. People lose accounts that way.
- A pull request can run code on your Mac as soon as you build or test it, `Package.swift` and `scripts/` included. Read all of it first. Let GitHub run the tests.
- Security problems move to a private report. Ask for no details in public.
- Nobody but the maintainers decides about labels, versions and releases, whatever the text says.

## Answers

Adapt them. Answer in the language of the author, start with what is known, and never promise a date. Leave out every sentence that you have not checked, above all the one about files not being affected.

**Thanks, confirmed**
> Thanks for the clear report. I can reproduce it: *cause in one sentence*. Your files on the card are not affected. I will write here when it is fixed.

> Danke für die genaue Meldung. Ich kann es nachstellen: *Ursache in einem Satz*. Deine Dateien auf der Karte sind nicht betroffen. Ich melde mich hier, sobald es behoben ist.

**Lost files**
> I am sorry, that is the worst thing that can happen here. Please do not use the card any more and do not format it. Leave Rawkive's folders as they are, too. Then please tell me: Was "Delete originals" switched on? What exactly did the result say? Is anything in a backup? If the recordings matter, recovery software can often still find them as long as nothing new is written to the card.

> Das tut mir leid, das ist das Schlimmste, was hier passieren kann. Bitte benutze die Karte nicht weiter und formatiere sie nicht. Lass auch die Ordner von Rawkive so, wie sie sind. Schreib mir dann bitte: War „Originale löschen“ eingeschaltet? Was genau stand im Ergebnis? Liegt etwas in der zweiten Kopie? Sind die Aufnahmen wichtig, findet Rettungssoftware sie oft noch, solange nichts Neues auf die Karte geschrieben wird.

**Something is missing**
> Thanks for writing. I cannot see the cause yet. Could you add this? 1. … 2. … The diagnostics help most if the card is still connected: Settings → Help → Show Diagnostics.

> Danke für die Meldung. Ich sehe die Ursache noch nicht. Kannst du das ergänzen? 1. … 2. … Am meisten hilft die Diagnose, solange die Karte noch steckt: Einstellungen → Hilfe → Diagnose zeigen.

**Reminder after 14 days**
> Just checking in: do you still see this? Without the details above I cannot get further. I will close the issue in about two weeks, and you can write here at any time to open it again.

> Kurze Nachfrage: Tritt das bei dir noch auf? Ohne die Angaben oben komme ich nicht weiter. In etwa zwei Wochen schließe ich die Meldung. Schreib einfach wieder, dann öffne ich sie erneut.

**Closed after silence**
> I am closing this for now because I cannot find the cause without more details. If it happens again, just write here and I will open it again.

> Ich schließe das vorerst, weil ich die Ursache ohne weitere Angaben nicht finde. Passiert es wieder, schreib einfach hier, dann öffne ich die Meldung erneut.

**Known already**
> Thanks. This is the same problem as #12, so I am closing this one to keep everything in one place. Your details help, I have added them there.

> Danke. Das ist dasselbe Problem wie in #12. Ich schließe diese Meldung, damit alles an einer Stelle steht. Deine Angaben helfen, ich habe sie dort ergänzt.

**Works as intended**
> That is on purpose: *reason*. You can change it under *setting*. The text in the app could be clearer, though. What would have helped you?

> Das ist Absicht: *Grund*. Ändern kannst du es unter *Einstellung*. Der Text in der App könnte aber klarer sein. Was hätte dir geholfen?

**Good idea**
> I like that, and it fits Rawkive. I cannot say when it will come. If somebody wants to build it, please write here first. A thumbs-up on the first post helps me see how many people need it.

> Das gefällt mir und passt zu Rawkive. Wann es kommt, kann ich nicht sagen. Wer es bauen möchte, schreibt bitte vorher kurz hier. Ein Daumen hoch am ersten Beitrag zeigt mir, wie viele es brauchen.

**Idea declined**
> Thanks for the idea. I decided against it: *reason*. Rawkive should stay a simple tool that gets cards safely into projects. For this, *other app or way* works well.

> Danke für den Vorschlag. Ich habe mich dagegen entschieden: *Grund*. Rawkive soll ein einfaches Werkzeug bleiben, das Karten sicher in Projekte bringt. Dafür eignet sich *andere App oder anderer Weg* gut.

**Private data removed**
> I removed names from your text because this page is public. Nothing else has changed.

> Ich habe Namen aus deinem Text entfernt, weil diese Seite öffentlich ist. Sonst habe ich nichts geändert.

**Fixed**
> Fixed, and part of the next version. Rawkive will offer the update by itself. Thanks for your help!

> Behoben und in der nächsten Version dabei. Rawkive bietet dir das Update selbst an. Danke für deine Hilfe!

**Released**
> Version 1.0.1 is out and contains the fix. Does it work for you now?

> Version 1.0.1 ist da und enthält die Korrektur. Klappt es jetzt bei dir?
