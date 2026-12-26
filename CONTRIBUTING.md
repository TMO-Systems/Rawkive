# Contributing

Bug reports and ideas are welcome, in English or German. Small fixes can go straight into a pull request. For anything bigger, please open an issue first. Issues labelled `good first issue` are a good start. We try to answer within a week. [docs/TRIAGE.md](docs/TRIAGE.md) shows how we work through issues.

## Getting started

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) ([Deutsch](docs/DEVELOPMENT.de.md)) shows how to build and test Rawkive and where to find what.

1. Fork the repository and create a branch.
2. Make your change. Everything in `Sources/RawkiveCore` needs a test. Texts exist in English and German. If you do not speak one of them, say so and we add it.
3. Run `scripts/test.sh` and add a line to `CHANGELOG.md` under "Unreleased". Create that section at the top if it is missing.
4. Open a pull request and say what changes for users. Pictures help if the interface changes.

## Rules

- **Recordings come first.** Never replace a file, never delete without a full comparison, and report every error. Changes here need a test that fails without them.
- **Test with copies.** Never try out deleting with a card you still need.
- **Nothing private.** No real names, paths or recordings in code, tests and pictures. `scripts/check-private.sh` looks for the usual suspects. GitHub shows the address in your commits to everybody. To hide it, use the noreply address from your GitHub settings.
- **No new dependencies** without a good reason.
- **Know your change.** Be able to explain every line. One topic per pull request.

By contributing you agree that your work is published under [GPL-3.0](LICENSE).
