# Lendlight

Two macOS apps in Swift that use an iMac 5K as a display over Thunderbolt. `Sender/` is `Lendlight.app`, `Receiver/` is `Lendlight Display.app`, and `CableCore/` holds the decisions and the protocol.

Read `docs/architecture.md` before changing code, and `docs/development.md` for building, test flags and all rules.

## Check a change

```sh
swift test --package-path CableCore --parallel
scripts/check-brightness.sh && scripts/check-input.sh
scripts/generate.sh   # after adding, moving or removing a file
xcodebuild -quiet -scheme Sender -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath build/check build
```

Use the scheme `Receiver` for the iMac's app.

## Debug and release apps

- Always build and test with the Debug configuration. Only `scripts/release.sh` makes release builds.
- The debug apps are `Lendlight Debug` and `Lendlight Display Debug`, with their own bundle IDs, permissions and keys. Only one of debug and release can run, so quit the release app first. Run the Mac's from its build folder, and copy the iMac's with `scripts/deploy-receiver.sh`.
- Never replace an installed release app by hand, except to install 0.10.0 once, the first version with an updater. The only way to upgrade it is to publish a new version on GitHub and let the app update itself.

## Commit messages

Follow the commitlint convention (`@commitlint/config-conventional`): `type(scope): subject`. No tool checks it, so check it yourself before each commit.

- **Type:** `feat`, `fix`, `perf`, `refactor`, `docs`, `test`, `build`, `ci`, `style`, `chore` or `revert`.
- **Scope:** optional, for a change to one part: `sender`, `receiver`, `cablecore`, `linktest`, `scripts` or `release`.
- **Subject:** imperative, starts in lower case, no full stop. The whole first line has at most 100 characters.
- **Body and footer:** a blank line before each, and lines of at most 100 characters. The body says what changes for the user and why.
- **Breaking change:** `!` before the colon and a `BREAKING CHANGE:` footer, for example when old and new versions of the apps can't work together.

Example: `feat(sender): show the cable speed in the menu`. Commits up to `851f707` are older than this rule. Don't rewrite them.

## Publish a release

Only when the user asks for it. Follow "Make a release" in `docs/development.md`, and write the notes from the commit history:

1. Read all commits since the last release, with their texts: `git log --reverse $(git describe --tags --abbrev=0)..HEAD`. Where a commit doesn't say what changes for the user, read its diff.
2. Write `build/release/notes-VERSION.md`, with the last release's notes as the pattern (`gh release view`):
   - **Summary:** one to three sentences on what is new for users, then which zip is for which Mac, with the version of each app.
   - **Changes since the last version:** grouped into New, Changed, Fixed and For developers, without empty groups. One line for each change that a user notices, in plain words, with its commits in brackets. Put commits for the same change together, and leave out tests, plans and measurements.
   - **All commits:** a link to `https://github.com/tuanht/lendlight/compare/vLAST...vVERSION`.
   - **Install** and **What to know before you try it:** bring them up to date. Say what wasn't tested, and claim nothing that wasn't.
3. Publish with `--notes-file`. Then download all files from the release page and compare them with `build/release/out`.
4. Check whether `README.md` describes the new features.

The repository is public, so no names, addresses or other private details go into the notes.

## Rules

- Commit on `master`. Ask before pushing.
- Ask before installing, closing or restarting an app on either Mac, except to quit the release app for a debug test, and before anything that needs a password or a click.
- Apple frameworks only, except Sparkle, which updates the releases. New decisions go into CableCore with a test.
- Never log keys. Never set a brightness level that is written in the code, except `BrightnessKeeper.darkest`.
- Update `docs/PROTOCOL.md` when the wire format changes, and `docs/measurements.md` with results from the real Macs.
- Never print or commit `.env`.
- Specs, plans and other working notes of superpowers stay on this Mac, because the repository is public. Write them to `docs/superpowers/`, which Git ignores, and never commit them, also when a skill says to. Never use `git add -f` there, and don't link to them from public files or name them in commit messages. What others need to know goes into `docs/architecture.md` or `docs/development.md`.
