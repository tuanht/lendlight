# Architecture

Lendlight uses an iMac 5K as a screen for another Mac over a direct cable, such as Thunderbolt.
The **Sender**, `Lendlight.app`, runs on the Mac you work on. The **Receiver**, `Lendlight Display.app`, runs on the iMac.
Both use **CableCore**, a Swift package with the protocol and the decisions, and the files in `Shared/`.
`linktest` is a separate command-line tool that measures the speed and delay of the cable.

```mermaid
flowchart LR
    subgraph Mac["Mac (Sender)"]
        V[Virtual display] --> C[Capture] --> T[Changed tiles]
    end
    subgraph iMac["iMac (Receiver)"]
        D[Decode tiles] --> P[Picture on the GPU] --> S[Screen]
    end
    T -- "frame, over TCP" --> D
    S -- "ack" --> T
```

See also [PROTOCOL.md](PROTOCOL.md) for the wire format, [measurements.md](measurements.md) for measured numbers,
[development.md](development.md) for building, and the [design](superpowers/specs/2026-12-27-lendlight-design.md).
The design can be older than the code. When they differ, the code is right.

## Where the code lives

| Folder | Contents |
| --- | --- |
| `Sender/` | The app on the Mac |
| `Receiver/` | The app on the iMac |
| `Shared/` | Source files for both apps that need macOS frameworks |
| `CableCore/` | The package: `Sources/CableCore` and its tests |
| `linktest/` | The cable test tool |
| `scripts/` | Project generation, deployment and checks |

In the table, names without a folder are in `CableCore/Sources/CableCore`.

| Concern | Main files |
| --- | --- |
| Finding and connecting | `Cable`, `DirectCable`, `Discovery`, `ConnectionPolicy`; `Sender/SenderRun`, `ReceiverBrowser`, `SenderChannel`; `Receiver/CableListener`, `StreamReceiver` |
| Approval and keys | `Handshake`, `Identity`, `Credentials`, `SecretStore`, `SealedInput`; `Sender/SenderApproval`; `Receiver/ReceiverApproval`, `ApprovalWindow` |
| Virtual display | `DisplaySize`, `DisplaySizePolicy`; `Sender/VirtualDisplay`, `SenderPicture`, `MirrorGuard`, `DisplaySizeWatcher` |
| Capture | `CaptureOrder`, `FramePacer`; `Sender/ScreenCapture`, `StreamSender` |
| Tiles, encoding, color | `TileGrid`, `TileCodec`, `NV12Tile`, `FramePacket`, `SentPicture`, `ColorPolicy`, `LinkEstimate`; `Sender/TileComparer` |
| Drawing | `DrawSchedule`, `StreamSize`; `Receiver/ReceivedPicture`, `PictureStore`, `PictureView`, `PicturePainter`, `Picture.metal`, `PictureWindow` |
| Speed test and performance rows | `SpeedTest`, `SpeedTestAnswer`, `IMacFeatures`, `Performance`; `Sender/SenderChannel`, `StreamSender`, `PerformanceRows`; `Receiver/StreamReceiver` |
| Brightness | `BrightnessPolicy`, `BrightnessKeeper`, `LightScale`, `BrightnessNote`, `BrightnessOwner`; `Shared/PanelBrightness`; `Sender/SenderBrightness`, `BrightnessKeys`; `Receiver/BrightnessControl` |
| Keyboard and trackpad | `SharingControl`, `InputControl`, `InputRouter`, `InputPlayback`, `InputEvent`; `Sender/SenderSharing`, `InputCapture`, `HangGuard`; `Receiver/InputPlayer`; `Shared/GestureEvent`, `LoopThread` |
| Menu and windows | `IMacLink`, `MacOverview`; `Sender/SenderApp`, `SenderModel`, `SenderView`; `Receiver/ReceiverApp`, `ReceiverModel`, `ReceiverView`; `Shared/MainWindowController` |
| Open at login | `LoginItem`, `LoginHandOver`; `Shared/LoginRow`; `Receiver/HandOver`, `dev.lendlight.receiver.agent.plist` |
| Window at the start | `AppStart`: open for the user, closed at login and after a crash, unchanged after an update |
| Updates of the releases | `UpdatePolicy`; `Shared/Updater`, `UpdateRows`; `scripts/release.sh`, `sign.sh` |
| Test modes | `Sender/main`, `TestModes`, `InputTest`, `GestureTest`, `BrightnessTest`; `Receiver/main`, `InputTest`, `BrightnessTest` |

A `--` flag such as `--loopback` (both apps on one Mac) or `--input-test` starts a test instead of the normal app.

## The central pattern

Decisions are plain types in CableCore. They need no screen, network or permission, so tests can run them directly.
The apps report **events** to them and carry out the **commands** that come back. Where time matters, the app passes it in.

- `ConnectionPolicy` decides when the Mac connects, retries, shows its picture and removes the virtual display. `SenderRun` feeds it.
- `BrightnessPolicy` decides what the iMac's brightness does. `BrightnessKeeper` carries that out through a small `BrightnessPanel` protocol.
- `InputControl` decides what the Mac does while it controls the iMac. `InputCapture` feeds it, and `InputPlayback` is its partner on the iMac.
- `DrawSchedule` decides when the iMac draws a frame. `PictureView` asks it.
- `UpdatePolicy` decides when a downloaded update may replace the app. `Updater` feeds it, and is the only file that uses Sparkle.
- `SpeedTest` decides how the Mac measures the cable. `SenderChannel` feeds it, and `SpeedTestAnswer` is its partner on the iMac.

Put a new decision in CableCore with a test, and keep the calls to macOS in the apps.

## How a frame travels

1. `VirtualDisplay` creates a screen on the Mac, so macOS treats the iMac as a monitor.
2. `ScreenCapture` uses ScreenCaptureKit (Apple's screen capture framework). Each frame comes with the areas that changed.
3. `StreamSender` keeps only the newest frame and the collected changed tiles (squares of 64 x 64 pixels).
4. `FramePacer` allows 3 unconfirmed frames. While they are all under way, new changes wait and are merged.
5. `TileComparer` drops tiles that did not really change. In heavy motion it compares only a sample.
6. Full-color tiles are compressed with LZ4 (a fast lossless method) on several cores. Reduced-color tiles are sent raw.
7. The frame goes out in parts of up to 240 tiles, so the iMac can decode while the rest is still coming.
8. `PictureStore` decodes into memory that the GPU can read, and the GPU copies the tiles into its textures.
9. `PictureView` draws with Metal (Apple's GPU interface) when `DrawSchedule` says so.
10. When the frame has appeared on the screen, the iMac sends an `ack` (a confirmation). If it cannot show it, it confirms after half a second.

### Full color and reduced color

Full color is 24 bits per pixel. Reduced color is NV12, where 2 x 2 pixels share one color value, so a frame is half as large.
`ColorPolicy` switches to it when the link stays busy for several frames. macOS then delivers NV12 itself.
After a short quiet time it switches back, and the tiles last sent in reduced color are sent again in full color.

### Sizes

macOS draws each size with two pixels per point. The default, 2560 x 1440, is 5120 x 2880 pixels, which is exactly the iMac's panel.
Each pixel then lands on one pixel of the panel. The Mac never sends more pixels than the panel has: larger sizes are shrunk during capture.
Smaller sizes are sent as they are, and the iMac's GPU enlarges them.

## Speed test and performance rows

The main window of `Lendlight.app` shows four rows for the connected iMac: cable speed, picture delay, frame rate and
data sent. The [design](superpowers/specs/2026-12-30-performance-design.md) says what each one means.

**The speed test** measures the cable speed, towards the iMac. It runs once in every connection, right after the iMac
allows the Mac and sends its features.

- The Mac sends messages of 1 MiB, and the iMac answers each on `receiver.network` with an empty one.
- Meanwhile the Mac holds back every other message except `heartbeat`, because the iMac takes no test after a `mode`.
- The picture starts only after the test: `SenderRun` waits for the first result before it lets `SenderPicture` create the
  virtual display and start the capture. With the display being created during the test, the test gave 9.2 to 15 Gbit/s
  instead of the 22 with the display off (measured on December 30, 2026). A virtual display from the connection before stays
  during the wait.
- The Mac waits at most 0.25 s for the features. It sends test messages for 0.3 s, at most 8 unanswered.
- After 1 s the test ends in any case, with the result so far. The connection goes on.
- Features that come after 0.25 s start no test, and the row shows "–".
- An older iMac app doesn't know the test and gets none. The row then says "Update Lendlight Display". It does so
  as soon as features without `speedTest` arrive, or after 2 s without any features.
- Both apps write one line about each test into the log of macOS (`logToSystem`), also in a release. The iMac's line says how
  long it worked on the data and how long it waited for more. [Development](development.md#speed-of-the-cable) says how to read it.

**The other three rows** come from `StreamSender`, once a second. It takes them from the numbers that it also logs.
They leave when the stream ends, and all rows leave with the connection.

**The way to the window** is apart from `SenderRun.Status`, because a new `Status` rebuilds the menu and is checked for
VoiceOver. That must not happen every second. `SenderRun.onPerformance` hands the numbers to `PerformanceModel`, which
only `PerformanceRows` observes.

## Connection, approval and encryption

- The iMac announces itself with Bonjour (Apple's local network discovery) on direct cables only, never on Wi-Fi.
  A direct cable is one whose addresses are all link-local, meaning that no router handed them out. Wi-Fi is also excluded by type and name.
- Both sides have a long-term key and prove it in a handshake. It is in a file that only the user can read, in `~/Library/Application Support/`.
  The Keychain would ask for the password after every update, because the releases have no Team ID. Versions up to 0.9.0 used it, and `MovingStore` takes the key over once. A new Mac is let in only after **Allow** on the iMac.
- Controlling the iMac's keyboard and trackpad needs a second approval.
- **Only `input` messages are encrypted and authenticated** (ChaCha20-Poly1305, with fresh keys for each connection).
  The picture and all other messages after the handshake are neither. This is why the cable must go straight from one Mac to the other.

## Updates

- [Sparkle](https://sparkle-project.org) downloads, checks and installs. It is the only framework that isn't Apple's. `Updater` creates it only with the flag `DISTRIBUTION`, which `scripts/release.sh` sets. Any other build asks nobody. A debug build has its own bundle ID (`AppIdentifier`), but shares the brightness lock and the check for a second copy with the release.
- Each app reads its own feed from the latest GitHub release. The feed isn't signed, but each zip is, with an EdDSA key whose public half is in the app.
- Sparkle hands over a block that installs the update. `Updater` keeps it, asks once a second whether the app is busy, and calls it after 60 quiet seconds. Sparkle also installs when the app quits.
- The releases have a self-signed certificate, so that macOS keeps the permissions. Without a Team ID, the hardened runtime needs the entitlement `com.apple.security.cs.disable-library-validation` to load Sparkle.
- launchd remembers the exact build of the iMac's app, because it has no Team ID, and refuses to start another one (`EX_CONFIG`, "needs LWCR update"). So the app registers **Open at login** again when its build has changed (`LoginItem.renew`). That takes about 40 seconds, because launchd notices the new build only when it tries again. The copy that launchd starts writes down its build, and that is the proof. A new login clears the refusal too, so an update that was installed when the app quit needs nothing more.
- While an update waits, turning off **Open at login** on the iMac installs it first. Otherwise Sparkle would replace the app under the copy that takes over.

## Brightness

Each app may set only its own Mac's level. On the iMac, only `BrightnessControl` sets the level or switches automatic brightness.
On the Mac, only `SenderBrightness` sets the level, and nothing switches automatic brightness. `scripts/check-brightness.sh` checks these rules.

The iMac doesn't get the Mac's slider position but the level with the same light. `LightScale` works it out from the light that macOS lists for the MacBook's screen.
It assumes an iMac 5K, whose light grows evenly up to 500 nits. Without the list, the iMac gets the same position.

Before the iMac follows the Mac, its earlier level and automatic setting are written to disk as a `BrightnessNote`.
They are given back when following ends. After a crash, the next start gives them back before a Mac is let in.
The app starts again by itself only if **Open at login** is on. A lock file (`BrightnessLock`) stops two processes from changing the brightness.

## Keyboard and trackpad

This works only while the display is off.

1. **Catch.** The Mac uses event taps (hooks that see input before other apps do). `InputRouter` decides which Mac gets each event.
2. **Seal.** `SealedInput` encrypts each packet, with a counter so that no packet can be replayed.
3. **Play.** `InputPlayer` on the iMac creates the same events with Core Graphics, as `InputPlayback` says.

**Pointer.** While controlling, the Mac freezes and hides its own pointer. It gets it back when control ends.
The pointer crosses at a screen edge (`EdgeCrossing`), or Control-Option-Command-K switches.

**Safety.** If the input thread stops answering, a watcher disables the tap and returns the pointer.
`HangGuard` is a second process that kills the app if the whole app stops while it holds the pointer or a tap.
If one side stops hearing the other, control ends, and the iMac releases every held key and button.
`scripts/check-input.sh` checks that input is caught and played only in the intended files, and that files that see keys do not log.

## Threads and queues

A queue runs blocks of work one after another. The main ones are listed here.

| Where | Name | Work |
| --- | --- | --- |
| Mac | `sender.run` | Connection decisions |
| Mac | `sender.picture` | Creating the virtual display and starting capture. Never on the main thread, because these calls wait for macOS |
| Mac | `sender.capture`, `sender.stream` | Receiving frames; comparing, encoding and pacing |
| Mac | `sender.network` | Reading and writing the connection |
| Mac | `sender.input` (a thread) | Event taps. It never waits for the network or the main thread |
| iMac | `receiver.network` | Connections, sessions and brightness |
| iMac | `receiver.work` | Handling frames and other messages, so that reading is not held up |
| iMac | `receiver.render` | Copying to the GPU and drawing |
| iMac | `receiver.input` (a thread) | Playing input. `input` messages skip `receiver.work` |

All names start with `dev.lendlight.`. Menus and windows run on the main thread.

## Private Apple interfaces

Apple does not document these or promise to keep them. A macOS update can remove them or change what they do.

| Interface | File | Used for |
| --- | --- | --- |
| `CGVirtualDisplay` classes | `Sender/VirtualDisplayAPI.h`, `VirtualDisplay.swift` | The virtual display. Nothing is shown without it |
| `DisplayServices` framework | `Shared/PanelBrightness.swift` | Reading and setting brightness. A missing function turns that part off |
| `CoreBrightness` framework, `BrightnessSystemClient` | `Shared/PanelBrightness.swift` | How much light the MacBook's screen gives. Without it, the iMac gets the same slider position |
| `CGSSetConnectionProperty`, `CGSMainConnectionID` | `Sender/CaptureSystem.swift` | Hiding the pointer while another app is in front |
| `SLEventCopyIOHIDEvent`, `IOHIDEventGet...` | `Shared/GestureEvent.swift` | Reading swipes |
| Gesture event types and field numbers | `CableCore/.../GestureFields.swift`, `Shared/GestureEvent.swift` | Reading and creating gestures |
| Unnamed event types and fields | `CableCore/.../CapturedEvent.swift`, `Sender/BrightnessKeys.swift` | Media and brightness keys, movement |
| Screen lock names and keys | `Sender/PowerState.swift`, `Receiver/PictureStage.swift`, `ApprovalWindow.swift` | Noticing a locked screen |

After a macOS update, check the display, brightness, pointer and gestures on real hardware. Unit tests cannot see these changes.
