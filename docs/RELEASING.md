# Publishing a version

## Once

1. Create the update key with `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account rawkive`. It prints the public key and keeps the private one in your keychain.
2. Export the private key with `generate_keys --account rawkive -x rawkive-key` and store that file **offline in two places**. Without it, installed apps can never be updated again. Then delete the file from your Mac.
3. In the repository settings, create the environment `release` with yourself as required reviewer. In a private repository, GitHub offers reviewers only in the Enterprise plan. Until the repository is public, **every pushed tag that starts with `v` publishes right away**, without a question. Add the private key there as the secret `SPARKLE_PRIVATE_KEY`. Add the public key as the repository variable `SPARKLE_PUBLIC_KEY`.
4. Protect `main` (the job `test` must pass) and tags that start with `v`. Turn on secret scanning, push protection and private vulnerability reporting.

## Every time

1. In `CHANGELOG.md`, rename "Unreleased" to the version (add the section if it is missing), such as `## 1.0.0 (2027-01-31)`. The pipeline uses this section as release notes and stops if it is missing.
2. Go through this list with a real card:
   - [ ] Insert the card: window, template and number of files are right
   - [ ] Import with two backups, and eject the card as soon as the main place is finished
   - [ ] Insert it again: "Already saved"
   - [ ] Delete originals, with a card whose contents exist elsewhere
   - [ ] Pull the card during an import: clear message, no broken files
   - [ ] Pull the second drive during an import: the first copy is complete
   - [ ] Update from the previous version
3. Push the tag, then approve the job:

   ```bash
   git tag v1.0.0 && git push origin v1.0.0
   ```

Tags such as `v1.1.0-beta.1` become pre-releases. Installed apps do not get them.

## Something is wrong with a version

Mark it as a pre-release on GitHub. The address for updates then points to the version before, and nobody else gets the broken one. Whoever already has it needs a new version with a higher number, because apps never go back.

## With an Apple developer account

`SIGN_IDENTITY` in `scripts/build-app.sh` is ready for a Developer ID certificate. Notarizing is not set up yet.
