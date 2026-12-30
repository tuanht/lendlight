# Automatic updates outside the App Store

Approved by Tuan on December 30, 2026.

## Why

People who download Lendlight from GitHub Releases have to notice a new version, download two zips and install both by hand.
Each release is signed ad hoc, so macOS takes it for a new app and asks for every permission again.

## Goals

- `Lendlight.app` and `Lendlight Display.app` from GitHub Releases update themselves.
- An update never interrupts the picture or the control of the iMac.
- Permissions survive an update.
- It stays free: no Apple Developer Program.

## Not goals

- Updating a build that somebody made themselves. Those have no working updater.
- Updating an iMac without internet, or sending an update over the cable.
- Updating v0.9.0. It has no updater, so its users install the next version by hand once.
- Beta versions, delta updates and going back to an older version.

**A failure even if it works:** an update that makes people allow Screen Recording or Accessibility again each time.

## Decisions by Tuan

- Free, with a self-signed certificate.
- Sparkle. It is the one exception to "Apple frameworks only".
- Automatic updates are disabled in builds that people make themselves.
- An update that finds no quiet moment for 7 days shows up in the menu. It never interrupts by itself.
- Tuan's own builds are signed with the release certificate too.
- The keys of the two Macs move from the Keychain into a file that only the user's account can read. Decided after the test on the MacBook, see "The keys of the two Macs".

## Approaches

| Way | Trade-off |
|---|---|
| **Sparkle in both apps** (chosen) | Well tested, and brings its own windows. A framework from outside, and a feed file with each release |
| Own updater in both apps | Apple frameworks only, but we would write and maintain the riskiest part, replacing a running app |
| The Mac updates both over the cable | Works for an iMac without internet. Needs new messages, and lets the cable replace a program |

Everything below is a proposal, unless it follows from the decisions above.

## What the user sees

A new section at the end of both main windows:

```
Update automatically                              [on]
Version 0.10.0                     [Check for Updates…]
```

- **Update automatically** is on by default. It checks once a day, except while an update waits, downloads in the background and installs at a quiet moment.
- When an update waits for a quiet moment, the second line says "Version 0.11.0 is ready", and the button is **Update Now**. That ends the picture for a moment, and the app opens again.
- After 7 days of waiting, the menu also gets the line "Update to 0.11.0", which does the same as **Update Now**. While an update waits, Sparkle looks for no newer one. The app checks again soon after the update.
- When it is off, the app checks only after a click on the button.
- A check by hand uses Sparkle's standard windows, also for errors.
- A failed automatic check shows nothing and is logged. The next one is a day later. If an update fails while the app is running, the second line says so, and the old version stays.
- If the very last step fails, after the app has quit, the old version stays on the disk but isn't opened again. Sparkle offers nothing better, so this is a known limit.
- If the app can't be replaced without an administrator's password, it doesn't update automatically. The second line says so and links to the release. Otherwise Sparkle would open its window over the picture.
- A build that somebody made themselves shows only its version, without the switch and the button.

## Quiet moment

`UpdatePolicy` in CableCore decides, with tests. The apps report events to it, and it answers when to install.

| App | Not quiet while |
|---|---|
| Lendlight | A display is connected or connecting, it controls the iMac, or its window is open |
| Lendlight Display | It shows a picture, a Mac controls it, it keeps the iMac unlocked for a connected Mac, or its window or an approval question is open |

It has to stay quiet for 60 seconds. An update also installs when the user quits the app. The app doesn't open again then.
Turning the switch off while an update waits doesn't cancel that one, because Sparkle installs it at the next quit.
While an update waits, turning off **Open at login** on the iMac must not let Sparkle replace the app under the new copy that starts then.

Sparkle offers this through `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)`. The app keeps the block and calls it when `UpdatePolicy` says so.
After the update, the app opens without a window, connects as usual and keeps its settings.

## Trust

Two separate secrets, both made once and kept in the Keychain of the Mac that builds releases:

| Secret | Purpose | If it is lost |
|---|---|---|
| Sparkle's EdDSA key | Proves that an update is genuine. The public half is in both apps | Another release can still update the apps if the certificate is the same. Sparkle accepts either, as long as `SURequireSignedFeed` and `SUVerifyUpdateBeforeExtraction` are off |
| Self-signed code signing certificate, valid for 20 years | Keeps macOS's permissions from version to version | Updates still install with the EdDSA key, but everybody has to grant the permissions again |

If both are lost, everybody has to install by hand again. So those two settings stay off, and the feed itself isn't signed. The zips are, so a changed feed can't install a program of somebody else. Both secrets need a backup outside this Mac, in a password manager. Neither may come into Git, `.env` or CI.
The certificate's name is "Lendlight Releases" and holds no personal name.

Somebody with one of the two secrets, and write access to the GitHub releases, could send any program to all users.
The GitHub account therefore needs two-factor authentication.

## Technical constraints

Checked in Sparkle's source, version 2.11.2:

- It needs macOS 12, so both apps can use it. Its license fits GPL-3.0. Add it to `THIRD_PARTY.md`, and put its license into the zips.
- Pin the exact version. It comes as a Swift package with a binary framework and a checksum.
- **Library validation:** releases use the hardened runtime, which loads a framework only with the same Team ID. A self-signed certificate has none. So releases need the entitlement `com.apple.security.cs.disable-library-validation`, and no other. Its price: somebody who can already change files in the app has it easier to load code into it.
- `release.sh` has to sign Sparkle's helpers, then the framework, then the app, all with the same certificate.
- Sparkle compares `CFBundleVersion`, which is always `1` today. It has to grow with each release.
- Sparkle finds the app in the folder inside the zip, so the zips keep their layout.
- Sparkle opens the app again itself. `launchd` doesn't watch that copy, so the iMac's app isn't opened again after a crash until the next login. The README already says this about a copy opened by hand. This stays a known limit.
- Without a Team ID, `launchd` also refuses to start the new build until the next login. The iMac's app registers **Open at login** again after an update, until `launchd` has started a copy of the new build. The tests on the real Macs showed this, after this design was approved.

The updater starts only in a build with the flag `DISTRIBUTION`, which `release.sh` sets. Nothing else may turn it on.

## Tuan's own builds

They have the same bundle ID as the releases. With the same certificate, macOS should take both for the same app, so Tuan can switch between them after granting the permissions once more. The test below checks this.

- A setting in `.env` names the certificate, for the Mac's app and for `deploy-receiver.sh`. Without it, a build uses an Apple Development certificate as today, so nothing changes for other people.
- A build signed this way needs the same entitlement as a release. It has no `DISTRIBUTION` flag, and so no updater.

## The keys of the two Macs

The test on the MacBook showed that a self-signed certificate doesn't keep access to the Keychain. macOS saves the hash of the exact build with each item (`cdhash:…` in its partition list), because the app has no Team ID. So every update would ask for the password, on both Macs.

- The identity and the list of trusted computers move into `~/Library/Application Support/<bundle ID>/`. The folder has the mode 700, each file 600, and the folder is left out of Time Machine backups.
- **Price:** any program that runs under the same account can read the keys without a question, and then pretend to be this computer to the other one. The Keychain would ask first.
- **Moving:** if a file is missing, the app reads the Keychain once, writes the file, and deletes the item from the Keychain. If macOS asks for the password then, it is the last time. If the user refuses, the app shows the alert as today and makes no new key by itself.
- A file that is there but can't be read is an error, never a reason for a new key.
- All builds do this, also those that people make themselves.

## Feed and release

- Each app has its own feed: `appcast-lendlight.xml` and `appcast-lendlight-display.xml`. Both are files of the GitHub release, reached by `https://github.com/tuanht/lendlight/releases/latest/download/…`. No server is needed.
- `release.sh` signs with the certificate, checks that the build number is higher than in the last release, signs both zips with the EdDSA key and writes both feeds. It still publishes nothing.
- The feed holds no release notes, only a link to the release on GitHub.
- The app sends no system profile. GitHub sees the IP address, as with any download.
- **Two versions at once:** the apps update at different times. Every release must work with all earlier ones that have an updater, because an iMac can stay behind for long. A new `version` of the protocol needs its own plan.

## First step: a test that can stop this

Before anything is built into Lendlight, a small test app with its own bundle ID checks on the MacBook, with Tuan's OK and clicks:

1. Sign version 1 with a self-signed test certificate, open it and allow Screen Recording, Accessibility and Local Network. Store an item in the Keychain, and turn on Open at login.
2. Let Sparkle update it to version 2 from a local feed.
3. See which permissions and Keychain access are left.
4. Replace it by hand with a build without the updater, signed with the same certificate, and look again.

Then repeat it on the iMac, for Accessibility, Local Network, the Keychain and the launchd agent.

| Result | Then |
|---|---|
| All survive | Build it as described |
| Screen Recording or Accessibility is lost in step 3 | Stop, and decide again |
| Something is lost only in step 4 | Go on with the updater, and decide again about Tuan's own builds |
| Local Network or Keychain access is lost, or macOS asks for it again with each update | Stop as well. Without them, the two Macs can't connect after an update |

On December 30, 2026, Local Network was blocked after two installs on the MacBook until Tuan switched it off and on. So this is a real risk.

## Checking it

- Tests in CableCore for `UpdatePolicy`.
- `release.sh` fails on a wrong signature, a missing or extra entitlement, or a build number that didn't grow.
- `release.sh` gets a test mode with another feed address, so that a test reaches no users. Its zips are never published.
- On both real Macs: update from one test release to the next, with a picture shown, while controlling, and after a quit. An update with a wrong signature must be refused.
- An own build must show no switch and make no request to GitHub.

## Documents to change

`CLAUDE.md` and `docs/development.md` (the exception for Sparkle, the release steps, the backup of the secrets), `docs/architecture.md`, `README.md`, `THIRD_PARTY.md`.

## Left to the builder

File names, the wording of errors, how the scripts make the feed, and how the state gets from Sparkle to the window.
