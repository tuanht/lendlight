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
- If the release app is running, quit it, then run the debug app from its build folder.
- Never replace an installed release app by hand, also not with `ditto` or `scripts/deploy-receiver.sh`. The only way to upgrade it is to publish a new version on GitHub and let the app update itself.

## Rules

- Commit on `master`. Ask before pushing.
- Ask before installing, closing or restarting an app on either Mac, except to quit the release app for a debug test, and before anything that needs a password or a click.
- Apple frameworks only, except Sparkle, which updates the releases. New decisions go into CableCore with a test.
- Never log keys. Never set a brightness level that is written in the code, except `BrightnessKeeper.darkest`.
- Update `docs/PROTOCOL.md` when the wire format changes, and `docs/measurements.md` with results from the real Macs.
- Never print or commit `.env`.
