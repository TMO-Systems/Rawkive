# Security

Please report security problems privately: **Security → Report a vulnerability** in this repository. Do not open a public issue.

You lost recordings, or an original was deleted without a verified copy? Please use the normal [form](https://github.com/TMO-Systems/Rawkive/issues/new/choose) and choose "Yes" at the first question. It is read first, and others should be warned. Report it privately only if somebody could cause it on purpose, for example with a prepared card or template file.

*Auf Deutsch: Sicherheitslücken bitte vertraulich melden, gern auf Deutsch. Verlorene Aufnahmen bitte über das normale Formular.*

Only the latest version gets fixes. Rawkive is a spare-time project, so there is no guaranteed response time.

## What to expect from Rawkive

- It deletes a file from a card only after reading the card and every copy completely and comparing them. The one exception has to be switched on: copies that are only in the cloud are then accepted without reading them. The card is compared with the checksum from the import, or by name, size and time if there is none.
- It never replaces an existing file.
- It connects to GitHub to look for updates and to nothing else. Updates and the list of updates are signed.
- It is not notarized by Apple yet. Download it only from the Releases page of this repository.
