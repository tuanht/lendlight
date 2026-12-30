# Development

How to build, test and change Lendlight. [Architecture](architecture.md) explains how it works, and [Protocol](PROTOCOL.md) what goes over the cable.

## Set up

You need Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) and an Apple Development certificate.

Copy `.env.example` to `.env` and fill it in. Git ignores the file. Never commit it.

| Variable | Meaning |
|---|---|
| `DEVELOPMENT_TEAM` | Your Apple Development team ID |
| `IMAC_HOST` | `user@host` of the iMac, which needs **Remote Login** turned on |

`project.yml` describes the Xcode project. `Lendlight.xcodeproj` is generated from it and not in Git. Run `scripts/generate.sh` after a fresh clone and whenever a source file is added, moved or removed.

## Build

| Scheme | Product | For |
|---|---|---|
| `Sender` | `Lendlight.app` | Apple silicon, macOS 14 or later |
| `Receiver` | `Lendlight Display.app` | Intel and Apple silicon, macOS 13 or later |
| `linktest` | `linktest`, a command-line tool | Intel and Apple silicon, macOS 13 or later |

```sh
scripts/generate.sh
xcodebuild -scheme Sender -configuration Debug -destination 'generic/platform=macOS' \
    -derivedDataPath build build
```

- **Debug and release** are two apps for macOS, so that a test can't harm the installed release:

  | | Release | Debug |
  |---|---|---|
  | Names | `Lendlight`, `Lendlight Display` | `Lendlight Debug`, `Lendlight Display Debug` |
  | Looks | Normal | Red icon in the menu bar, `(DEBUG)` in the window's title |
  | Bundle IDs | `dev.lendlight.sender`, `dev.lendlight.receiver` | The same with `.debug` at the end |
  | Made by | `scripts/release.sh` | `xcodebuild`, `scripts/deploy-receiver.sh` |
  | Certificate | Lendlight Releases | Your Apple Development certificate |
  | Updates | By itself, from GitHub | None |

  Permissions, keys, settings and **Open at login** are separate, so allow and connect the debug apps once. They never turn on **Open at login** by themselves. Only one of the two can run on a Mac: the second one opens the window of the first and ends. Quit the release first.
- **Signing:** always sign with the same certificate. With another one, macOS asks for the permissions again. The iMac's firewall also drops connections to a program without a valid signature.
- **Without a certificate:** add `CODE_SIGNING_ALLOWED=NO` to see whether the code builds. That is what CI does.
- **Older compilers:** CI uses an older Xcode, which can give up on a long expression ("unable to type-check this expression in reasonable time"). Split such an expression into steps.

## Run on the Mac

Quit Lendlight, then open the build:

```sh
open "build/Build/Products/Debug/Lendlight Debug.app"
```

## Run on the iMac

Quit both Lendlight Display and Lendlight Display Debug there. Then `scripts/deploy-receiver.sh` builds the debug app and copies it to `~/Applications` on the iMac. It never touches the release. Open the app there.

Never replace a release by hand. It updates itself after a new version is published. Only the first one with an updater, 0.10.0, has to be installed by hand.

If **Open at login** is on, macOS's `launchd` starts the app after a login and again after a crash. A copy that you open by hand is not watched. To start the watched copy without a new login, run this on the iMac:

```sh
launchctl kickstart gui/$(id -u)/dev.lendlight.receiver.debug.agent
```

The agent of the release has no `.debug` in its name. After an update, launchd refuses the release until it has registered itself again, which takes about a minute.

`ps` shows that copy as `Contents/MacOS/Lendlight Display Debug`, without the name of the app bundle.

## Test

```sh
swift test --package-path CableCore --parallel
scripts/check-brightness.sh
scripts/check-input.sh
```

- **The tests** cover CableCore, which holds the decisions and the protocol. They need no iMac and no permission. `--parallel` runs each test in a process of its own at the same time as others, so two tests must not share a settings name or a file.
- **The check scripts** fail if brightness, event taps or posted events are used outside the files meant for them, or if a file that sees keys writes a log.
- **CI** (`.github/workflows/ci.yml`) runs both scripts and the tests, and builds both apps unsigned. It runs for each push to `master` and each pull request, but skips these steps when only docs changed. Tags don't start it.
- **On the real Macs:** the apps have no test targets. Capture, drawing, brightness, permissions and input have to be tried on both Macs. Write the results into [measurements](measurements.md).

### Test flags

With one of these flags, an app starts a test in place of its menu and window. Quit the normal app first. Output goes to the terminal, or to a file with `open --stdout FILE`.

`Lendlight.app`:

| Flag | What it does |
|---|---|
| `--display-test`, `--mirror-test` | Create the virtual display, try its sizes, and undo mirroring |
| `--capture-test [size]` | Captures the virtual display and checks the list of changes |
| `--brightness-test` | Prints brightness and brightness keys, and changes nothing |
| `--input-test [gestures …]` | Measures the trackpad together with the iMac, which needs `--input-test` too |
| `--verify` | Sends checksums. The iMac logs `match` or `MISMATCH` |
| `--pattern` | Covers the virtual display with single-pixel lines, which show any scaling |
| `--whole-frames`, `--in-flight <1 to 6>` | Send every tile, or another number of frames at a time |
| `--seconds <n>` | Ends after this time |
| `--loopback`, `--untrusted` | Connect to a receiver on the same Mac, also as an unknown Mac |
| `--ask` | Stands in for one click on **Connect display** |

`Lendlight Display.app`:

| Flag | What it does |
|---|---|
| `--window` | Shows the picture in a small window |
| `--loopback`, `--full-screen`, `--untrusted` | The other side of a test on one Mac |
| `--brightness-test`, `--input-test [gestures]` | The iMac's part of these tests |
| `--fail-automatic-switch` | The normal app, which then can't switch automatic brightness |

A release ignores `--loopback`, `--untrusted` and `--ask`. The other flags work there too.

### Speed of the cable

Run `linktest serve` on the iMac and `linktest run --seconds 30` on the Mac. `scripts/gpu-test.py` measures GPU use and power, and asks for your password.

If an app shows a low **Cable speed**, look at what both apps wrote about their speed tests, also in a release. Run this on each Mac:

```sh
/usr/bin/log show --last 1d --info --predicate 'subsystem == "dev.lendlight" AND category == "speed"'
```

- **Much time working on the iMac:** Lendlight Display was slow. If the CPU time is much shorter than that, macOS didn't let it run.
- **Much time waiting on the iMac:** the data came late, so look at the cable and the Mac.

## Release

Only `scripts/release.sh` makes release builds. It needs the [two secrets](#the-two-secrets) in the login Keychain. It builds with the configuration Release and the flag `DISTRIBUTION`, which turns the updater on and the flags that skip an approval off. It signs with the certificate **Lendlight Releases** instead of Apple's. It stops if a signature, an entitlement, an architecture, a version or a feed isn't as it should be, or if a file contains the path of your home folder.

`build/release/out` is emptied at the start, so move files that you still need out of it.

### Make a release

1. In `project.yml`, raise the build number of each app that has changed by one (`LENDLIGHT_BUILD`, `DISPLAY_BUILD`), and give it the version of the release (`LENDLIGHT_VERSION`, `DISPLAY_VERSION`). Sparkle compares only the build numbers. Leave both numbers of an app without changes. Commit.
2. Run `scripts/release.sh`. It builds and signs the apps with a new build number, and takes the zip and the feed of the other one from the last release. It checks them and puts two zips, two feeds (`appcast-….xml`) and `SHA256SUMS` into `build/release/out`. It publishes nothing.
3. Try the zips on both Macs, downloaded with a browser, so that macOS treats them as it does for others.
4. Write the notes into `build/release/notes-VERSION.md`: a summary, and the changes from the commits since the last release. [CLAUDE.md](../CLAUDE.md#publish-a-release) says what belongs in them.
5. Push the commit, tag it and make the release:

   ```sh
   git tag vVERSION && git push origin vVERSION
   gh release create vVERSION build/release/out/* --verify-tag --title "Lendlight VERSION" \
       --notes-file build/release/notes-VERSION.md
   ```

### Versions

The two apps can have different versions. A release has one version, which is also its tag, and the apps that are new in it get that one. An app without changes keeps its version and its build number:

| Release | New | Lendlight | Lendlight Display |
|---|---|---|---|
| 0.10.0 | Both | 0.10.0 (2) | 0.10.0 (2) |
| 0.11.0 | Lendlight | 0.11.0 (3) | 0.10.0 (2) |
| 0.12.0 | Lendlight Display | 0.11.0 (3) | 0.12.0 (3) |

If the code of an app has changed but its build number hasn't, `release.sh` warns you and leaves the app as it is. 0.10.0 needs both apps, because 0.9.0 has no feeds to take over.

### What is on the release page

Every release has these five files, also when only one app is new, because the apps look for their feeds in the latest release. This is 0.11.0:

| File | Content |
|---|---|
| `Lendlight-0.11.0.zip` | New |
| `appcast-lendlight.xml` | New, names the zip of 0.11.0 |
| `Lendlight-Display-0.10.0.zip` | The same file as in 0.10.0, so that both apps are on one page |
| `appcast-lendlight-display.xml` | The same file as in 0.10.0, and still names the zip there |
| `SHA256SUMS` | The hashes of both zips |

Write the version of each app into the notes. Don't delete an old release, because a later feed can still name its zip. A release that is marked as a pre-release reaches nobody.

**Every release must work with all earlier ones since 0.10.0,** because the two apps update at different times. A new `version` of the protocol needs its own plan.

### The two secrets

| Secret | Where | If it is lost |
|---|---|---|
| Certificate **Lendlight Releases**, self-signed, valid until December 2046 | Login Keychain of the Mac that builds releases | Everybody has to grant the permissions again |
| Sparkle's EdDSA key, account `lendlight` | The same Keychain | Updates still install if the certificate is the same |

If both are lost, everybody has to install by hand again. So both need a backup in a password manager. Never put them into Git, `.env` or CI. Leave `SURequireSignedFeed` and `SUVerifyUpdateBeforeExtraction` off, because with them, a lost EdDSA key couldn't be replaced any more.

A self-signed certificate has no Team ID. So macOS blocks a downloaded app until the user allows it, and an app would lose its items in the Keychain with each update. That is why the keys of the two Macs are in files. A **Developer ID** certificate and Apple's notarization would end both.

### Try an update

`scripts/release.sh --test-feed http://localhost:8765 1` builds a release that looks for updates on the same Mac, and puts it into `build/release/test/1`. Install that one, then build number 2 and serve its folder:

```sh
python3 -m http.server 8765 --bind localhost --directory build/release/test/2
```

Never publish a test release.
## Rules of the code

- **Frameworks:** only Apple's in the apps, except Sparkle, which only `Shared/Updater.swift` uses. XcodeGen is a build tool.
- **Decisions** go into CableCore with a test. The apps report events and carry out commands.
- **Brightness:** `Shared/PanelBrightness.swift` alone loads the private functions. Never set a level that is written in the code. The one exception is `BrightnessKeeper.darkest`, while the Mac's screen sleeps. Save the iMac's level and automatic setting before changing them, and always give them back.
- **Input:** catch and play it only in the files that `scripts/check-input.sh` names. Never log a key. Control works only while the picture is off.
- **Network:** direct cables only, never Wi-Fi. Judge a message by its header before reserving memory for it.
- **Wire format:** little-endian, with nothing that only Apple can read. Update [Protocol](PROTOCOL.md) with every change.
- **Display sizes** stand once, in `DisplaySizes`. Never send more pixels than the iMac's panel has.
- **Code from others:** name the source file and commit at the top of the file, keep the copyright notice, and list it in [THIRD_PARTY.md](../THIRD_PARTY.md). Lendlight is GPL-3.0, so the other licence has to fit.

The [design](superpowers/specs/2026-12-27-lendlight-design.md), the [UI design](superpowers/specs/2026-12-28-lendlight-ui-design.md) and the [plans](superpowers/plans/) say why things are as they are. Where they differ from the code, the code is right.
