# Automatic Updates Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Lendlight and Lendlight Display from GitHub Releases update themselves with Sparkle, at a quiet moment and without losing permissions.

**Architecture:** `UpdatePolicy` in CableCore decides when to install. One `Updater` in `Shared/` wraps Sparkle and starts only with `DISTRIBUTION`. Release scripts sign with a self-signed certificate and write one feed per app.

**Tech stack:** Swift, SwiftUI, XcodeGen, Sparkle 2.11.2, `codesign`, sh.

**Spec:** `docs/superpowers/specs/2026-12-30-auto-update-design.md` (approved)

## Global constraints

- Sparkle is pinned to exactly 2.11.2. It is the only framework that isn't Apple's.
- The updater runs only in `DISTRIBUTION` builds. Own builds make no request to GitHub.
- `SURequireSignedFeed` and `SUVerifyUpdateBeforeExtraction` stay off.
- The only entitlement is `com.apple.security.cs.disable-library-validation`.
- No secret goes into Git, `.env` or CI, or gets printed.
- Commit on `master`. Ask before each push, install, app restart, password or click.
- Every task ends with the checks in `CLAUDE.md`, for both schemes, and a commit.

## Review focus

- The Mac wakes from sleep with an update waiting: 60 fresh quiet seconds must pass first (Task 2).
- The picture comes back just before the install: it must not install (Task 2).
- The app lies in a folder that needs an administrator, or runs from Downloads (translocated): no Sparkle window over the picture (Task 3).
- Quitting is cancelled or fails after the install began: **Update Now** still works (Task 2).
- "Open at login" is turned off on the iMac while an update waits: no swap under the new copy (Task 4).

## Task 1: Permission test (can stop everything)

**Files:** a throwaway app in `build/update-test/`, ignored by Git. Results go to `docs/measurements.md`.

- [x] Ask Tuan before starting. It installs a test app on both Macs and needs clicks, and perhaps a password.
- [x] Make a self-signed test certificate with the code signing usage. Note whether `codesign` accepts it without a trust setting.
- [x] Build `dev.lendlight.updatetest`, versions 1 and 2: hardened runtime, the one entitlement, Sparkle, a login agent like the receiver's. It shows the state of Screen Recording, Accessibility, Local Network, a Keychain item and the agent.
- [x] On the MacBook: grant everything to version 1, let Sparkle install version 2 from a local feed, and write down what is left.
- [x] Replace it by hand with a build without Sparkle but with the same certificate, and look again.
- [x] Repeat on the iMac, without Screen Recording.
- [x] Remove the test app, its agent, its permissions and the test certificate from both Macs.
- [x] Commit the results. **Stop and ask Tuan** if the update loses a permission or Keychain access, or macOS asks again. If only the hand-made build loses something, drop the `.env` certificate from Task 5 and ask about own builds.

## Task 2: `UpdatePolicy` in CableCore

**Files:** create `CableCore/Sources/CableCore/UpdatePolicy.swift` and `CableCore/Tests/CableCoreTests/UpdatePolicyTests.swift`. Modify `MacOverview.swift`, `IMacOverview.swift` and their tests.

**Produces:**

```swift
public struct UpdatePolicy: Equatable, Sendable {
    public enum State: Equatable, Sendable { case idle, waiting(String), failed, cannotReplace }
    public static let quietTime = 60.0, menuTime = 7 * 86_400.0   // seconds
    public private(set) var state: State
    public init(canReplace: Bool)
    public mutating func setBusy(_ isBusy: Bool, uptime: Double)
    public mutating func woke(uptime: Double)
    public mutating func ready(_ version: String, uptime: Double, date: Date)
    public mutating func failed()
    public mutating func shouldInstall(uptime: Double) -> Bool   // true once for each quiet period
    public func menuTitle(date: Date) -> String?                 // "Update to 0.11.0"
    public func line(version: String) -> String                  // second line of the window
}
extension MacOverview { public var isBusyForUpdate: Bool { get } }
extension IMacOverview { public func isBusyForUpdate(keepsUnlocked: Bool) -> Bool }
```

- [x] Write failing tests for `UpdatePolicy`:
  - `shouldInstall` is false at 59 s of quiet and true at 60 s, then false until the next quiet period.
  - `setBusy(true)` at 59 s, then false: the 60 s start again. `woke` starts them again too.
  - It is false without a waiting update, while busy, and after `failed()`.
  - `state` stays `.waiting` after `shouldInstall` was true, so **Update Now** can be repeated.
  - `menuTitle` is nil at 6 days 23 hours and "Update to 0.11.0" at 7 days.
  - `line` gives "Version 0.10.0", "Version 0.11.0 is ready", "The update couldn't be installed." and "This copy can't update itself. Download the new version."
  - `init(canReplace: false)` starts as `.cannotReplace`, and `ready` doesn't change that.
- [x] Write failing tests for the overviews:
  - Mac: busy while controlling. Busy with `asking`, `connecting`, `connected` or `lost`, unless `isPaused`. Quiet with `none` and `refused`.
  - iMac: busy while the display is `on` or `unknown`, while controlled, or while connected with `keepsUnlocked`. Quiet with the display `off` and nothing else.
- [x] Run `swift test --package-path CableCore --filter UpdatePolicyTests`, see it fail, implement, see it pass.
- [x] Commit "Decide when an update may install".

## Task 3: Sparkle and `Updater`

**Files:** create `Shared/Updater.swift`. Modify `project.yml`, `THIRD_PARTY.md`, `Shared/SettingsPage.swift` only if the release link fits there.

**Consumes:** `UpdatePolicy`. **Produces:**

```swift
@MainActor final class Updater: NSObject, ObservableObject {
    static let isAvailable: Bool                     // true only with DISTRIBUTION
    @Published private(set) var policy: UpdatePolicy
    @Published var isAutomatic: Bool                 // Sparkle's check and download settings together
    var isBusy: () -> Bool                           // asked once a second while an update waits
    func start()                                     // does nothing if not available
    func check()                                     // Sparkle's own windows
    func installNow()
    func openRelease()                               // the latest release on GitHub
}
```

- [x] `project.yml`: add the package with `exactVersion: 2.11.2` to Sender and Receiver, embedded.
- [x] `project.yml`: add `SUFeedURL` from a setting `UPDATE_FEED`, `SUPublicEDKey`, `SUEnableAutomaticChecks` and `SUAutomaticallyUpdate` as true, and `SUScheduledCheckInterval` 86400. Set `SUEnableSystemProfiling` to false.
- [x] `Updater`: return true from `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)`, keep the block, and call it when `shouldInstall` is true. Check `isBusy()` once more right before.
- [x] `canReplace` is false if the app is translocated, or if the bundle or its folder isn't writable or belongs to another user. Then Sparkle's automatic checks stay off.
- [x] Log failed automatic checks and show nothing. Call `failed()` only for a failed download, check of the signature, or install.
- [x] Report `NSWorkspace.didWakeNotification` with `woke`.
- [x] Without `DISTRIBUTION`, create no Sparkle object at all.
- [x] Build both schemes with and without `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DISTRIBUTION`. Commit "Add Sparkle behind the release flag".

## Task 4: Window, menu and the iMac's login copy

**Files:** create `Shared/UpdateRows.swift`. Modify `SenderView`, `SenderApp`, `ReceiverView`, `ReceiverApp`, `ReceiverModel`, `LoginHandOver.swift` and its tests.

**Consumes:** `Updater`, `isBusyForUpdate`. **Produces:** `UpdateRows(updater:)`, a last section for both windows, and `UpdateMenuLine(updater:)`.

- [x] `UpdateRows`: the switch **Update automatically**, then the line and one button: **Check for Updates…**, **Update Now** or **Download…**. Own builds show only "Version X".
- [x] `UpdateMenuLine` stands above "Open Lendlight…" and "Open Lendlight Display…", only when `menuTitle` isn't nil.
- [x] Lendlight's `isBusy`: `overview.isBusyForUpdate`, or the main window is open.
- [x] Lendlight Display's `isBusy`: `isBusyForUpdate(keepsUnlocked:)`, `PictureStage.shared.isInUse`, `PictureStage.shared.isAsking` or `keeper.isMainWindowOpen`. Check that `isAsking` covers both approval questions.
- [x] Failing test first, `testUpdatesBeforeTurningOff`: `LoginHandOver.turnOff(updateWaits: true)` returns `.updateFirst`, and `false` returns `.startCopy` or `.wait` as today.
- [x] For `.updateFirst`, save `turnsOffLoginAfterUpdate` in the settings and call `installNow()`. The next start removes the note and turns the login item off. launchd didn't start that copy, so it keeps running.
- [x] Start the updater after `model.start()` in both apps, never in a test mode.
- [x] Commit "Show updates in the windows and menus".

## Task 5: Signing, feeds and release

**Files:** create `scripts/sign.sh`, `scripts/release.entitlements`. Modify `scripts/release.sh`, `scripts/deploy-receiver.sh`, `.env.example`, `project.yml`.

- [x] Ask Tuan, then make the certificate "Lendlight Releases" (20 years, no personal name) and the EdDSA key with Sparkle's `generate_keys --account lendlight`. Put the public key into `project.yml`.
- [x] **Tuan** exports both into the password manager and confirms it. No release before that.
- [x] `scripts/sign.sh APP IDENTITY` signs Sparkle's helpers, then the framework, then the app, with the hardened runtime and the entitlement, and verifies the result.
- [x] `.env` gets the optional `SIGNING_IDENTITY`. If set, `deploy-receiver.sh` runs `sign.sh` after the build. Without it, nothing changes.
- [x] `release.sh`: build unsigned, run `sign.sh`, and add Sparkle's license to the zips.
- [x] `release.sh` fails if the signer isn't "Lendlight Releases", if the entitlements aren't exactly the one, or if `CURRENT_PROJECT_VERSION` isn't higher than in `project.yml` of the last tag.
- [x] `release.sh` signs both zips with `sign_update` and writes `appcast-lendlight.xml` (macOS 14.0) and `appcast-lendlight-display.xml` (macOS 13.0). The zip address contains the version tag, and the feed links to the release.
- [x] `release.sh --test-feed URL` builds with that feed and writes to `build/release/test`, so that it can't be mixed up with a real release.
- [x] Try each failure once: wrong certificate, extra entitlement, same build number. Commit "Sign releases and write the update feeds".

## Task 6: Real Macs and documents

- [x] Ask Tuan before each install. Install test release A on both Macs, and grant the permissions once.
- [ ] Offer test release B from a local feed, and check on both Macs. **Update Now** with the picture on and mixed versions are still open, the rest is done:
  - It waits while the picture is shown and while controlling, and installs after 60 quiet seconds.
  - It installs on quit and stays closed. **Update Now** works with the picture on, and the picture comes back.
  - Permissions, the pairing and Open at login are still there, and macOS doesn't ask for the Keychain.
  - Moving from the Keychain asks at most once, and the two Macs stay paired.
  - A zip with a changed byte is refused, and the old version keeps running.
  - An old Lendlight Display works with the new Lendlight, and the other way round.
- [x] Check with an own build: only the version is shown, and nothing goes to GitHub.
- [x] Write the results into `docs/measurements.md`.
- [x] Update `CLAUDE.md`, `docs/development.md`, `docs/architecture.md`, `README.md` and `THIRD_PARTY.md`: the exception for Sparkle, the release steps, the backup of the secrets, and that v0.9.0 users update by hand once and grant permissions again.
- [x] Commit "Describe automatic updates". Publishing 0.10.0 is a separate step that Tuan has to ask for.

## Task 7: Key file instead of the Keychain (after Task 2)

Added after Task 1 on the MacBook. The number is only the order of writing: it is done right after Task 2, and no release goes out without it.

**Files:** modify `CableCore/Sources/CableCore/SecretStore.swift`, `Credentials.swift`, `Identity.swift`, `Shared/MissingKeyAlert.swift`, `docs/architecture.md`. Create `CableCore/Tests/CableCoreTests/SecretStoreTests.swift`.

**Produces:**

```swift
public struct KeyFolder: SecretStore { public init(_ folder: URL) }          // one file per account
public struct MovingStore: SecretStore { public init(from old: RemovableStore, to new: SecretStore) }
public protocol RemovableStore: SecretStore { func remove(_ account: String) throws }   // Keychain, MemoryStore
```

- [x] Failing tests for `KeyFolder`, in a temporary folder: a missing file reads as nil. Written data is read back. Folder 700 and file 600, also after a second write and when they were looser before. A file that can't be read throws. The folder is excluded from backups.
- [x] Failing tests for `MovingStore`: it reads the new store first and doesn't touch the old one then. Otherwise it copies the value and removes the old item. A failed read of the old store throws and writes nothing. A failed write keeps the old item. A failed removal still returns the value.
- [x] `Credentials.saved()` and `Identity.loadOrCreate(name:)` use both. Only the two bundle IDs get a folder, as with the Keychain.
- [x] Change the text of `MissingKeyAlert`, so that it fits the file and the last question of the Keychain.
- [x] Run the checks of `CLAUDE.md`. Commit "Keep the keys in a file instead of the Keychain".

## How to carry it out

- **Native (recommended):** I do all tasks in this session, and one fresh reviewer checks everything at the end. The tasks build closely on each other, and two of them need you at the Macs.
- **Subagent-driven:** a fresh agent for each task and a review after each. More thorough, and costs more.
