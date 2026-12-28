# Lendlight Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Two Mac apps that make a 2019 iMac 5K a display for an M1 MacBook Pro or an M1 Mac mini over one Thunderbolt cable, with no video encoding.

**Architecture:** The sender (the MacBook or the mini) creates a virtual 5K display, captures it with ScreenCaptureKit, and sends only changed 64-pixel tiles, LZ4-compressed, over TCP. The receiver (iMac) patches those tiles into one Metal texture and draws it full screen. All logic that needs no screen lives in a tested Swift package, `CableCore`, and the wire format holds nothing Mac-only.

**Tech Stack:** Swift 5.9 or later, Xcode 16 or later, XcodeGen, Network, ScreenCaptureKit, Metal, Compression, CryptoKit, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-27-lendlight-design.md`

This plan covers version 1 only. The Linux sender (phase 2) gets its own plan after version 1 works.

## Global Constraints

- Sender: macOS 14.0 or later, arm64. Receiver: macOS 13.0 or later, built universal so it runs on the Intel iMac.
- Apple frameworks only in the apps. XcodeGen is a build tool, not a dependency.
- Lendlight is free and licensed under GPL-3.0. The repository is private during the design work and public from the first build session.
- Code may be reused from OpenDisplay (GPL-3.0, Copyright 2026 Philip Poloczek) and TargetBridge (MIT, Copyright 2026 Marco Caciotti). Keep their copyright notices, name the source file and commit in a comment at the top of each reused file, say what was changed, and list it in `THIRD_PARTY.md`.
- Reuse small, whole files that fit a task's interface, not large parts of either app. Never reuse TargetBridge's brightness code.
- Brightness goes through one file, `Shared/PanelBrightness.swift`, which loads Apple's private `DisplayServices` functions while the app runs. Only `Receiver/BrightnessControl.swift` may set a level or switch automatic brightness, and only on the iMac's built-in screen. Never use `IODisplaySetFloatParameter` or `CoreDisplay_Display_SetUserBrightness`.
- Never send or set a brightness level that is written in the code. Every level comes from the MacBook's own screen, a key press, or the iMac's saved level.
- Switch the iMac's automatic brightness only to start or end following. Write its earlier state to disk first, and always put it back. While following is off, never touch it.
- Following the MacBook is off by default. That default stands once, as `BrightnessDefaults.followMacBook = false` in `CableCore`.
- Write no brightness code before Gate 2 passes, except the pure rules in Task 11 steps 1 and 2.
- Virtual display: 5120 x 2880 pixels, 2560 x 1440 points, 60 Hz, extending any other screen and never mirroring it. On a mini it may be the only screen.
- One sender build serves both Macs. Decide by what is present (another screen, a battery), never by model name.
- Never change the Mac's system sleep settings, such as `pmset disablesleep`.
- Wire format: little-endian, no Apple-only encodings. Use `COMPRESSION_LZ4_RAW`, never `COMPRESSION_LZ4`, because the latter adds Apple's own framing.
- Listen and connect on direct cables only, never on Wi-Fi.
- Sign every build with one stable Apple Development identity. Ad-hoc signing resets the Screen Recording permission on each build.
- App name `Lendlight`; the sender shows as "Lendlight" and the receiver as "Lendlight Display"; bundle IDs `dev.lendlight.sender` and `dev.lendlight.receiver`. Do not use the name DisplayLink, which is a trademark.

## Review Focus

1. **Cable pulled in the middle of a frame:** no crash and no half-drawn frame; the first frame after reconnecting is a full one. (Tasks 2 and 9)
2. **Garbage or an oversized length from another device:** the connection closes before memory is reserved. (Task 2)
3. **iMac app reinstalled, so its key changed but its name did not:** it asks for approval again instead of trusting the name. (Task 8)
4. **Disconnect clicked, then the Macs sleep and wake:** they stay disconnected. (Task 9)
5. **A second computer connects while one is streaming:** it is told the iMac is busy and the first is undisturbed. (Task 8)
6. **The iMac app crashes, or the cable is pulled, while the iMac follows the MacBook:** the iMac gets back its earlier level and automatic setting. (Task 11)
7. **A brightness key is held while the pointer moves to the other screen:** one screen changes until the key is released, and no half key press reaches macOS. (Task 11)
8. **The MacBook's lid closes while the iMac follows:** the level falling to 0 is never copied to the iMac. (Task 11)
9. **The iMac's automatic brightness can't be switched off, or Tuan turns it on by hand while following:** the iMac doesn't follow, the menu says why, and the app doesn't keep switching. (Task 11)

## What needs the real Macs

| Work | Needs |
|---|---|
| All `swift test` steps, and building the apps | Any Mac with Xcode, including a rented or cloud one |
| Task 3 steps 4 and 5, gate 1 | The sending Mac, the iMac and the cable |
| Tasks 5 and 6, gate 2 | The same, plus TargetBridge |
| Checks on two Macs in Tasks 7 to 12 | The same, repeated on the MacBook and the mini in Task 12 |

With no Macs at hand, do only Task 1, Task 2, Task 3 steps 1 to 3, Task 4, and steps 1 and 2 of Tasks 6 to 9 and Task 11. In those tasks, leave the remaining steps unchecked. This is shared logic that stays useful even if a gate fails and the design changes. Do not build screens, menus, sleep handling or brightness control before gate 2 passes.

## Before you start (Tuan)

- [ ] Xcode is installed on the Mac you build on and signed in with your Apple developer account. Note the 10-character Team ID.
- [ ] XcodeGen is installed on the same Mac: `brew install xcodegen`.
- [ ] On the iMac, turn on Remote Login (System Settings > General > Sharing), so builds can be copied over.
- [ ] The Thunderbolt cable connects both Macs, and "Thunderbolt Bridge" shows in Network settings on both.
- [ ] The iMac's display is set to its default size (2560 x 1440), with "Automatically adjust brightness" on. Lendlight turns it off by itself while following, and back on afterwards.
- [ ] Optional, and possible today: run `sh scripts/imac-auto-brightness-test.sh` in Terminal on the iMac. It shows in about 30 seconds whether an app can switch the iMac's automatic brightness.
- [ ] On the MacBook, "Automatically adjust brightness" is on too (System Settings > Displays). Following needs it.
- [ ] If testing on the MacBook: it is on its charger, using another port, with the lid open and Low Power Mode off.
- [ ] If testing on the mini: a monitor is plugged in, or Screen Sharing is on, for the first setup and for restarts.

## File Structure

```
project.yml                         XcodeGen: Sender, Receiver, linktest
scripts/generate.sh                 runs XcodeGen with DEVELOPMENT_TEAM from .env
scripts/deploy-receiver.sh          builds the Receiver and copies it to the iMac
scripts/imac-auto-brightness-test.sh  already here: can the iMac's automatic brightness be switched?
LICENSE, THIRD_PARTY.md             GPL-3.0 text, and credits for reused code
.github/workflows/test.yml          runs the CableCore tests on a GitHub Mac
docs/PROTOCOL.md                    the wire format, for the later Linux sender
docs/measurements.md                results from the two gates and final checks
CableCore/Package.swift             package, macOS 13+
CableCore/Sources/CableCore/
  Message.swift, MessageDecoder.swift   framing of all messages
  FramePacket.swift                     encoding of one picture update
  TileGrid.swift, TileCodec.swift       tile geometry, BGR24 and LZ4
  NV12Tile.swift, YCbCr.swift           4:2:0 tiles and the color math
  ColorPolicy.swift                     full or reduced color
  FramePacer.swift                      at most 2 frames in flight
  DirectCable.swift                     which network interfaces count
  Identity.swift, Handshake.swift       keys and approval
  ConnectionPolicy.swift                auto-connect and retry rules
  BrightnessDefaults.swift              following the MacBook is off
  BrightnessMessage.swift               levels and key steps on the wire
  BrightnessPolicy.swift                following, your adjustment, restoring
  BrightnessKeyRouter.swift             which key presses belong to the iMac
CableCore/Tests/CableCoreTests/     one test file per source file
linktest/main.swift                 command-line speed and delay test
Shared/PanelBrightness.swift        the private brightness functions, used by both apps
Sender/                             virtual display, capture, menu bar app, brightness reading and keys
Receiver/                           listener, Metal view, approval window, brightness control
```

---

## Milestone 1: is the cable fast enough?

### Task 1: Project skeleton and direct cable detection

**Files:**
- Create: `project.yml`, `scripts/generate.sh`, `.env.example`, `.gitignore`, `CableCore/Package.swift`, `CableCore/Sources/CableCore/DirectCable.swift`
- Test: `CableCore/Tests/CableCoreTests/DirectCableTests.swift`

**Interfaces:**
- Produces: `struct InterfaceInfo { let name: String; let isUp: Bool; let addresses: [String] }`, `enum DirectCable { static func isDirect(_ i: InterfaceInfo) -> Bool; static func current() -> [InterfaceInfo] }`

A direct cable is an interface that is up and has only link-local addresses (`169.254.0.0/16` or `fe80::/10`). A router or DHCP server gives an interface other addresses, so this rule also excludes office and home networks.

- [ ] **Step 1: Write the failing tests**

```swift
func testBridgeWithOnlyLinkLocalIsDirect() {
    XCTAssertTrue(DirectCable.isDirect(.init(name: "bridge0", isUp: true, addresses: ["169.254.10.2", "fe80::1"])))
}
func testRoutableAddressIsNotDirect() {
    XCTAssertFalse(DirectCable.isDirect(.init(name: "en0", isUp: true, addresses: ["192.168.1.5", "fe80::1"])))
}
func testDownOrEmptyIsNotDirect() {
    XCTAssertFalse(DirectCable.isDirect(.init(name: "bridge0", isUp: false, addresses: ["169.254.10.2"])))
    XCTAssertFalse(DirectCable.isDirect(.init(name: "bridge0", isUp: true, addresses: [])))
}
func testInternalInterfacesAreExcluded() {
    for name in ["awdl0", "llw0", "utun3", "anpi0", "lo0"] {
        XCTAssertFalse(DirectCable.isDirect(.init(name: name, isUp: true, addresses: ["fe80::1"])), name)
    }
}
```

- [ ] **Step 2:** Run `swift test --package-path CableCore`. Expected: fails to compile, `DirectCable` not found.
- [ ] **Step 3:** Implement `DirectCable`. `current()` reads `getifaddrs`, merges addresses by name and strips `%scope` suffixes.
- [ ] **Step 4:** Run `swift test --package-path CableCore`. Expected: all pass.
- [ ] **Step 5:** Write `project.yml` with targets `Sender` (app, macOS 14.0), `Receiver` (app, macOS 13.0, `ARCHS: "arm64 x86_64"`) and `linktest` (tool, macOS 13.0, universal), all using `CableCore`. `CODE_SIGN_STYLE: Automatic`, `DEVELOPMENT_TEAM` from `.env`. Both apps set `LSUIElement: true`, `NSLocalNetworkUsageDescription`, and `NSBonjourServices: ["_lendlight._tcp"]`. App bodies are empty for now.
- [ ] **Step 6:** Run `scripts/generate.sh && xcodebuild -scheme Receiver build`. Expected: `BUILD SUCCEEDED`, and `lipo -archs` on the binary prints `x86_64 arm64`.
- [ ] **Step 7:** Check that `LICENSE` holds the full GPL-3.0 text, and add an empty `THIRD_PARTY.md`. Add `.github/workflows/test.yml`, which on each push runs `swift test --package-path CableCore` and an unsigned build of both apps (`CODE_SIGNING_ALLOWED=NO`) on a GitHub-hosted macOS runner. Expected after the first push: the run is green.
- [ ] **Step 8:** Commit: `git add -A && git commit -m "Add project skeleton and direct cable detection"`

### Task 2: Message framing

**Files:**
- Create: `CableCore/Sources/CableCore/Message.swift`, `CableCore/Sources/CableCore/MessageDecoder.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/MessageTests.swift`

**Interfaces:**
- Produces: `enum MessageType: UInt8 { case hello = 1, welcome, proof, decision, frame, ack, heartbeat, requestKeyframe, status, goodbye, brightness }`, `struct Message { let type: MessageType; let payload: Data; func encoded() -> Data }`, `struct MessageDecoder { mutating func append(_ data: Data) throws -> [Message]; mutating func reset() }`, `enum WireError: Error { case tooLarge, unknownType, malformed }`

Header is 8 bytes: payload length `UInt32`, type `UInt8`, three zero bytes. Largest payload is 64 MiB; before approval it is 4 KiB, set through `MessageDecoder(limit: Int)` and a settable `limit`.

- [ ] **Step 1: Write the failing tests**

```swift
func testRoundTripSplitIntoSingleBytes() throws {
    let bytes = Message(type: .hello, payload: Data([1, 2, 3])).encoded()
    var decoder = MessageDecoder(limit: 4096), out: [Message] = []
    for b in bytes { out += try decoder.append(Data([b])) }
    XCTAssertEqual(out.count, 1)
    XCTAssertEqual(out[0].type, .hello)
    XCTAssertEqual(out[0].payload, Data([1, 2, 3]))
}
func testOversizedLengthIsRejectedFromHeaderAlone() {
    var decoder = MessageDecoder(limit: 4096)
    XCTAssertThrowsError(try decoder.append(Data([0xff, 0xff, 0xff, 0x7f, 1, 0, 0, 0])))
}
func testUnknownTypeIsRejected() {
    var decoder = MessageDecoder(limit: 4096)
    XCTAssertThrowsError(try decoder.append(Data([0, 0, 0, 0, 200, 0, 0, 0])))
}
func testResetDropsHalfAMessage() throws {
    var decoder = MessageDecoder(limit: 4096)
    let bytes = Message(type: .frame, payload: Data(count: 100)).encoded()
    XCTAssertTrue(try decoder.append(bytes.prefix(50)).isEmpty)
    decoder.reset()
    XCTAssertEqual(try decoder.append(Message(type: .heartbeat, payload: Data()).encoded()).map(\.type), [.heartbeat])
}
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter MessageTests`. Expected: fails to compile.
- [ ] **Step 3:** Implement both types. Check the length against `limit` before reserving memory.
- [ ] **Step 4:** Run the same command. Expected: all pass.
- [ ] **Step 5:** Describe the header and message types in `docs/PROTOCOL.md`. Commit: `git commit -am "Add message framing"`

### Task 3: Link test and gate 1

**Files:**
- Create: `linktest/main.swift`, `docs/measurements.md`

**Interfaces:**
- Consumes: `DirectCable.current()`, `Message`, `MessageDecoder`
- Produces: `linktest serve` and `linktest run --seconds <n>`

- [ ] **Step 1:** Implement `serve`: list direct cables, listen with `NWListener` on the first one (`requiredInterface`, `noDelay`), and print the interface name.
- [ ] **Step 2:** Implement `run`: find the server with Bonjour type `_lendlighttest._tcp`, then connect on that same interface. Pinning the interface matters because macOS can route link-local traffic over Wi-Fi. Send 16 MiB messages for `n` seconds each way, then 1,000 small round trips on an idle link and 1,000 under load. Print Gbit/s each way, plus median and 99th percentile delay in ms.
- [ ] **Step 3:** Check on one Mac first, with a hidden `--loopback` flag: `linktest serve --loopback` and `linktest run --loopback --seconds 2`. Expected: two speeds and four delays, none zero.
- [ ] **Step 4 (Tuan and Claude Code):** copy `linktest` to the iMac and run `serve` there. On the sending Mac, run `linktest run --seconds 30` three times. Expected: the interface is a Thunderbolt one, usually `bridge0`, and never the Wi-Fi interface.
- [ ] **Step 5:** Record all numbers, macOS versions and cable model in `docs/measurements.md`. Commit.

**Gate 1:** sender-to-iMac speed, median of three runs. Record the result and the motion target it sets.

| Speed | Decision | Target for full-screen motion |
|---|---|---|
| Below 8 Gbit/s | Stop and report. Try MTU 9000 on both ends first, then a different cable | None |
| 8 to 11 Gbit/s | Go on, and tell Tuan that 60 fps is not certain | Speed divided by 0.177, less 10% (about 41 fps at 8) |
| 11 Gbit/s or more | Go on | 55 fps or more |

One reduced-color 5K frame is 0.177 Gbit, so 60 of them need 10.6 Gbit/s before any overhead.

---

## Milestone 2: is it better than TargetBridge?

### Task 4: Tiles and picture updates

**Files:**
- Create: `CableCore/Sources/CableCore/TileGrid.swift`, `TileCodec.swift`, `FramePacket.swift` (same folder)
- Test: `CableCore/Tests/CableCoreTests/TileTests.swift`, `FramePacketTests.swift`

**Interfaces:**
- Produces:
  - `struct TileGrid { init(width: Int, height: Int, tileSize: Int = 64); var count: Int; func rect(_ index: Int) -> PixelRect; func tiles(touching rects: [PixelRect]) -> IndexSet }`
  - `struct PixelRect: Equatable { let x, y, width, height: Int }`
  - `enum PixelFormat: UInt8 { case bgr24 = 0, nv12 = 1 }`
  - `struct EncodedTile { let index: UInt32; let bytes: Data; let isCompressed: Bool }`
  - `enum TileCodec { static func encode(bgra: UnsafeRawPointer, stride: Int, rect: PixelRect, index: Int) -> EncodedTile; static func decode(_ tile: EncodedTile, rect: PixelRect, into bgra: UnsafeMutableRawPointer, stride: Int) throws }`
  - `struct FramePacket { let number: UInt32; let captureNanos: UInt64; let width, height: Int; let format: PixelFormat; let isKeyframe: Bool; let tiles: [EncodedTile]; func encoded() -> Data; init(decoding: Data) throws }`

Frame payload, after the message header:

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | frame number |
| 4 | 1 | pixel format: 0 = BGR24, 1 = NV12 full range, BT.709 matrix |
| 5 | 1 | 1 = keyframe, holding every tile |
| 6 | 2 | tile size, 64 |
| 8 | 4 | width |
| 12 | 4 | height |
| 16 | 4 | tile count |
| 20 | 8 | capture time in nanoseconds, sender's own clock |
| 28 | 8 each | tile index `UInt32`, stored size `UInt32` |
| then | | tile bytes, in the same order |

A tile whose stored size equals its raw size is uncompressed. Use the LZ4 result only when it saves at least 10%.

- [ ] **Step 1: Write the failing tests**

```swift
func testGridFor5K() {
    let g = TileGrid(width: 5120, height: 2880)
    XCTAssertEqual(g.count, 3600)                       // 80 x 45
    XCTAssertEqual(g.tiles(touching: [.init(x: 60, y: 0, width: 8, height: 1)]), IndexSet([0, 1]))
}
func testEdgeTilesAreClipped() {
    XCTAssertEqual(TileGrid(width: 100, height: 70).rect(3), .init(x: 64, y: 64, width: 36, height: 6))
}
func testRandomTileSurvivesExactly()      // 64x64 random BGRA, alpha 255: decode(encode(x)) == x
func testFlatTileIsCompressed()           // one color: isCompressed == true, bytes.count < 12_288
func testNoiseTileIsStoredRaw()           // random: isCompressed == false, bytes.count == 12_288
func testPacketRoundTrip()                // three tiles, all fields equal after init(decoding:)
func testPacketWithTileOutsideGridThrows()
func testPacketWithWrongSizesThrows()     // truncated data, and stored sizes that exceed the payload
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "TileTests|FramePacketTests"`. Expected: fails to compile.
- [ ] **Step 3:** Implement. Drop alpha when encoding, write 255 when decoding.
- [ ] **Step 4:** Run the same command. Expected: all pass.
- [ ] **Step 5:** Add the table to `docs/PROTOCOL.md`. Commit: `git commit -am "Add tile and frame encoding"`

### Task 5: Virtual display and capture

**Files:**
- Create: `Sender/VirtualDisplayAPI.h`, `Sender/Sender-Bridging-Header.h`, `Sender/VirtualDisplay.swift`, `Sender/ScreenCapture.swift`, `Sender/main.swift`

**Interfaces:**
- Produces: `final class VirtualDisplay { init?(name: String, serial: UInt32); var displayID: CGDirectDisplayID { get } }`, `struct CapturedFrame { let surface: IOSurface; let dirty: [PixelRect]; let captureNanos: UInt64 }`, `final class ScreenCapture { init(displayID: CGDirectDisplayID); var onFrame: ((CapturedFrame) -> Void)?; var onStop: ((Error) -> Void)?; func start() async throws; func stop() async }`

- [ ] **Step 1:** Reuse OpenDisplay's `Mac/CGVirtualDisplayPrivate.h` as `Sender/VirtualDisplayAPI.h`, and read its `Mac/VirtualDisplay.swift` for the known traps, such as macOS falling back to 1x or mirroring the new display. Print the runtime's properties for `CGVirtualDisplayDescriptor` and note in `docs/measurements.md` whether it has color primaries and white point.
- [ ] **Step 2:** Implement `VirtualDisplay`: `hiDPI = 1`, one mode of 2560 x 1440 at 60 Hz, size 597 x 336 mm, a serial that stays the same between runs so macOS remembers the arrangement. If primaries exist, set Display P3. After creation, select the 2x mode with `CGDisplaySetDisplayMode`, because macOS may start in 1x.
- [ ] **Step 3:** Implement `ScreenCapture`: `width 5120`, `height 2880`, `pixelFormat kCVPixelFormatType_32BGRA`, `colorSpaceName CGColorSpace.displayP3`, `minimumFrameInterval 1/60`, `queueDepth 5`, `showsCursor true`. Skip frames whose status is not `.complete`.
- [ ] **Step 4:** Add a `--capture-test` flag to `main.swift`. It opens a borderless window with a red 100 x 100 point square at a known place on the virtual display, moves it 10 times, and prints each frame's dirty rectangles in pixels.
- [ ] **Step 5:** Run it and allow Screen Recording. Expected: "Displays" settings shows 2560 x 1440 on a second screen, and the printed rectangles cover the square's old and new place in pixels. If macOS reports points, multiply by 2 in `ScreenCapture`; downstream code receives pixels only.
- [ ] **Step 6:** Commit: `git commit -am "Add virtual display and screen capture"`

### Task 6: Bare picture on the iMac and gate 2

**Files:**
- Create: `CableCore/Sources/CableCore/FramePacer.swift`, `Sender/StreamSender.swift`, `Receiver/main.swift`, `Receiver/StreamReceiver.swift`, `Receiver/PictureView.swift`, `scripts/deploy-receiver.sh`
- Test: `CableCore/Tests/CableCoreTests/FramePacerTests.swift`

**Interfaces:**
- Consumes: everything from Tasks 2, 4 and 5
- Produces: `struct FramePacer { init(maxInFlight: Int = 2); mutating func offer(dirty: IndexSet) -> IndexSet?; mutating func acknowledged() -> IndexSet?; mutating func reset(all: IndexSet) }`, `final class PictureView: NSView { func apply(_ packet: FramePacket) throws; func checksum() -> String; var onPresented: ((UInt32) -> Void)? }`

`offer` returns the tiles to send now, or `nil` when two frames are unconfirmed. Held-back tiles are merged, and `acknowledged()` returns them once there is room. The caller always reads pixels from the newest captured frame, so no old frames queue up.

- [ ] **Step 1: Write the failing tests**

```swift
func testThirdFrameWaitsAndMerges() {
    var p = FramePacer()
    XCTAssertEqual(p.offer(dirty: [1]), [1])
    XCTAssertEqual(p.offer(dirty: [2]), [2])
    XCTAssertNil(p.offer(dirty: [3]))
    XCTAssertNil(p.offer(dirty: [4]))
    XCTAssertEqual(p.acknowledged(), [3, 4])
}
func testNothingDirtySendsNothing()       // offer(dirty: []) == nil and uses no slot
func testResetAsksForEveryTile()          // after reset(all: 0..<9), next offer(dirty: [1]) returns 0..<9
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter FramePacerTests`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Implement `PictureView`: one `bgra8Unorm` texture of 5120 x 2880, a `CAMetalLayer` with `colorspace = displayP3` and `drawableSize` 5120 x 2880. Decode tiles in parallel, upload each with `replace(region:)`, draw 1:1 with nearest sampling, and call `onPresented` from the drawable's presented handler. Reject a packet as a whole before touching the texture, so no half-frame shows.
- [ ] **Step 4:** Implement `StreamReceiver`: listen on the direct cable, no approval yet, borderless full-screen window. Send `ack` with the frame number once the frame is presented. Control-Option-Command-D closes the window.
- [ ] **Step 5:** Implement `StreamSender`: one keyframe, then the dirty tiles only. Encode tiles in parallel with `DispatchQueue.concurrentPerform`. Log once a second: fps, Mbit/s, and capture-to-ack delay.
- [ ] **Step 6:** Add `--whole-frames` (send every tile each frame) and `--verify` (once a second the sender sends a SHA-256 of the picture as it stands after that frame; the receiver compares its texture and logs `match` or `MISMATCH`).
- [ ] **Step 7:** Write `scripts/deploy-receiver.sh`: build Release and copy to `$IMAC_HOST:~/Applications/` with `scp`. Run both apps. Expected: the virtual desktop shows on the iMac, and `--verify` prints only `match` for 60 seconds of normal use.
- [ ] **Step 8 (gate 2, Tuan runs the `sudo` commands):** with the same Mac, power source and screen brightness each time (a MacBook on its charger with the lid open), run the same three-minute script with TargetBridge at 5120 x 2880, then with this app, with and without `--whole-frames`: one minute idle, one minute scrolling a long web page full screen, one minute of full-screen video. During each: `sudo powermetrics --samplers gpu_power -i 1000 -n 180`. Record GPU active residency, GPU power and Activity Monitor's CPU use in `docs/measurements.md`. Commit.

**Gate 2:** while idle and while scrolling, the sending Mac's average GPU active residency is at least a quarter lower than TargetBridge's. If not, stop and report; the cost is then in drawing the second 5K desktop, and polish won't fix it. The quarter is a proposal for Tuan to adjust.

---

## Milestone 3: full color that keeps up

### Task 7: Skip unchanged tiles and reach 5K60 in motion

**Files:**
- Create: `CableCore/Sources/CableCore/YCbCr.swift`, `NV12Tile.swift`, `ColorPolicy.swift` (same folder), `Sender/TileComparer.swift`, `Receiver/Picture.metal`
- Modify: `Sender/ScreenCapture.swift`, `Sender/StreamSender.swift`, `Receiver/PictureView.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/YCbCrTests.swift`, `NV12TileTests.swift`, `ColorPolicyTests.swift`

**Interfaces:**
- Consumes: `PixelRect`, `EncodedTile`, `PixelFormat`, `CapturedFrame`, `FramePacer`
- Produces:
  - `enum YCbCr { static let toRGB: simd_float3x3; static func rgb(y: UInt8, cb: UInt8, cr: UInt8) -> SIMD3<UInt8> }`, full range, BT.709 matrix. The Metal shader receives `toRGB` as a uniform, so the tested numbers are the ones used.
  - `struct NV12Planes { let y: UnsafeRawPointer; let yStride: Int; let cbcr: UnsafeRawPointer; let cbcrStride: Int }`
  - `enum NV12Tile { static func encode(_ planes: NV12Planes, rect: PixelRect, index: Int) -> EncodedTile; static func decode(_ tile: EncodedTile, rect: PixelRect) throws -> (y: Data, cbcr: Data) }`
  - `struct ColorPolicy { mutating func frameArrived(linkBusy: Bool, at time: TimeInterval) -> PixelFormat; mutating func sentReduced(_ tiles: IndexSet); mutating func tilesToRepair(at time: TimeInterval) -> IndexSet? }`
  - On `ScreenCapture`: `func setFormat(_ format: PixelFormat) async throws`. On `CapturedFrame`: `let format: PixelFormat`

**No processor converts color.** ScreenCaptureKit delivers NV12 itself during motion, and the iMac's GPU turns it back into RGB. Converting 5K60 tile by tile on the CPU is what this task avoids.

Rules: switch to `.nv12` after 5 busy frames in a row. Return to `.bgr24` after 0.15 seconds without a busy frame. At that point `tilesToRepair` returns every tile last sent in reduced color, once.

An NV12 tile is its Y rows followed by its CbCr rows. Tiles start on multiples of 64, so chroma always lines up.

- [ ] **Step 1: Write the failing tests**

```swift
func testFourBusyFramesStayFullColor()
func testFifthBusyFrameSwitchesToReduced()
func testRepairAfterQuietPeriod() {
    var p = ColorPolicy()
    for i in 0..<5 { _ = p.frameArrived(linkBusy: true, at: Double(i) / 60) }
    p.sentReduced([4, 5])
    XCTAssertNil(p.tilesToRepair(at: 0.10))
    XCTAssertEqual(p.tilesToRepair(at: 0.25), [4, 5])
    XCTAssertNil(p.tilesToRepair(at: 0.30))
    XCTAssertEqual(p.frameArrived(linkBusy: false, at: 0.31), .bgr24)
}
func testGrayStaysGray()                  // cb = cr = 128, y in 0...255: r, g and b all equal y
func testPureRed()                        // y 54, cb 99, cr 255: r >= 253, g <= 3, b <= 3
func testNV12TileSurvivesExactly()        // random planes: decode(encode(x)) == x
func testNV12TileSize()                   // 64x64 noise gives 6_144 bytes
func testOddSizedTileRoundsChromaUp()     // 3x3 gives 9 + 2*2*2 = 17 bytes
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "YCbCrTests|NV12TileTests|ColorPolicyTests"`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Implement `setFormat` with `SCStream.updateConfiguration`: `kCVPixelFormatType_32BGRA` for `.bgr24`; `kCVPixelFormatType_420YpCbCr8BiPlanarFullRange` with `colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2` for `.nv12`. Log how long it takes until the first frame in the new format. If macOS sends no new frame on a still screen, restart the stream instead.
- [ ] **Step 4:** Implement `TileComparer { init(grid: TileGrid); func changed(in frame: CapturedFrame, candidates: IndexSet) -> IndexSet }`. It keeps a copy of the last sent picture and drops candidate tiles whose bytes are equal. A tile last sent in the other format always counts as changed. This covers change lists that are broader than the real change.
- [ ] **Step 5:** Receiver: keep the BGRA texture, and add an `r8Unorm` Y texture (5120 x 2880), an `rg8Unorm` CbCr texture (2560 x 1440) and an 80 x 45 `r8Uint` map that says which format each tile was last sent in. The shader reads the map and picks the source, keeps chroma sampling inside its own tile, and converts with `YCbCr.toRGB`. `--verify` compares each tile's stored bytes in the format it was sent.
- [ ] **Step 6:** Sender: a frame is `linkBusy` when `FramePacer.offer` holds it back. Follow `ColorPolicy` with `setFormat`. Run a timer every 50 ms for `tilesToRepair`, since a still screen delivers no new frames; when it returns tiles, switch to `.bgr24` and send them from the first full-color frame.
- [ ] **Step 7:** Check full-screen motion with a 5K, 60 fps test clip that changes every pixel, for 60 seconds. Expected: the log shows `nv12`, the frame rate meets the target from Gate 1, and the delay stays under 30 ms without growing. Record the CPU and GPU use of both Macs.
- [ ] **Step 8:** Pause the clip. Expected: `bgr24` within half a second, and `--verify` prints `match` on the paused picture.
- [ ] **Step 9:** Check scrolling a full-screen page. Expected: 55 fps or more and delay under 30 ms. Record both.
- [ ] **Step 10:** Add the NV12 tile layout to `docs/PROTOCOL.md`. Commit: `git commit -am "Skip unchanged tiles and send reduced color in motion"`

If Step 7 misses its target, find the slow stage before changing anything: log the time for capture, compression, sending, decoding and drawing. For NV12 frames, try skipping LZ4 first, since video rarely compresses.

---

## Milestone 4: daily use

### Task 8: Discovery and approval

**Files:**
- Create: `CableCore/Sources/CableCore/Identity.swift`, `Handshake.swift` (same folder), `Sender/ReceiverBrowser.swift`, `Receiver/ApprovalWindow.swift`
- Modify: `Sender/StreamSender.swift`, `Receiver/StreamReceiver.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/HandshakeTests.swift`

**Interfaces:**
- Produces: `struct Identity { let name: String; let publicKey: Data; func sign(_ data: Data) throws -> Data; static func loadOrCreate(name: String) throws -> Identity }`, `struct TrustedPeers { func contains(_ publicKey: Data) -> Bool; mutating func add(_ publicKey: Data, name: String); mutating func remove(_ publicKey: Data) }`, `struct ReceiverHandshake { mutating func receive(_ m: Message, trusted: TrustedPeers, isBusy: Bool) throws -> [Action] }`, and `SenderHandshake` with the same shape without `isBusy`, where `enum Action: Equatable { case send(Message), askUser(name: String), start, refuse(Reason) }` and `enum Reason: String { case busy, declined, badSignature, version }`

Keys are Ed25519 (`Curve25519.Signing`), kept in the Keychain. Messages are JSON with sorted keys:

1. `hello` from the sender: `version` 1, `name`, `key`, 32-byte `nonce`.
2. `welcome` from the receiver: the same fields plus `width` and `height`.
3. `proof` from each side: a signature over `"lendlight-1" + role + sender nonce + receiver nonce + sender key + receiver key`.
4. `decision` from the receiver: `allowed`, `waiting`, or a refusal reason.

- [ ] **Step 1: Write the failing tests**

```swift
func testKnownPeerStartsWithoutAsking()
func testUnknownPeerAsksThenStartsOnAllow()
func testUnknownPeerIsRefusedOnDecline()
func testSameNameWithNewKeyAsksAgain()        // trusted key A named "MacBook Pro", hello with key B, same name
func testReplayedProofIsRefused()             // valid proof from an earlier nonce: .refuse(.badSignature)
func testSecondSenderGetsBusy()               // isBusy true: .refuse(.busy), no askUser
func testNewerVersionIsRefused()              // version 2: .refuse(.version)
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter HandshakeTests`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Receiver: advertise `_lendlight._tcp` with one `NWListener` per direct cable (`requiredInterface`). TXT record: `v=1`, `id` = first 16 hex digits of the SHA-256 of the key, `state` = `ready` or `busy`. Rebuild the listeners when `NWPathMonitor` reports a change. Keep the decoder limit at 4 KiB until `start`.
- [ ] **Step 4:** Sender: `ReceiverBrowser` publishes `[FoundReceiver]`, where `struct FoundReceiver: Identifiable { let id: String; let name: String; let state: String; let endpoint: NWEndpoint; let interface: NWInterface }`, keeping only results seen on a direct cable. Connect with `requiredInterface` set to that interface.
- [ ] **Step 5:** `ApprovalWindow` text: "Let “{name}” use this iMac as its display?" with buttons **Allow** and **Don't Allow**.
- [ ] **Step 6:** Check on both Macs. Expected: the iMac is found within 2 seconds of plugging in the cable; it asks once and never again; and with the cable out and both on the same Wi-Fi, nothing is found.
- [ ] **Step 7:** Add the handshake to `docs/PROTOCOL.md`. Commit: `git commit -am "Add discovery and approval"`

### Task 9: Auto-connect and the menu bar app

**Files:**
- Create: `CableCore/Sources/CableCore/ConnectionPolicy.swift`, `Sender/SenderApp.swift`, `Receiver/ReceiverApp.swift`
- Modify: `Sender/StreamSender.swift`, `Receiver/StreamReceiver.swift`, both `main.swift` files
- Test: `CableCore/Tests/CableCoreTests/ConnectionPolicyTests.swift`

**Interfaces:**
- Produces: `struct ConnectionPolicy { enum Event { case found(id: String, trusted: Bool), lost, connected, failed, userConnect(id: String), userDisconnect, woke, otherScreens(present: Bool) }; enum Command: Equatable { case connect(id: String), retry(after: TimeInterval), removeDisplay(after: TimeInterval), keepDisplay, none }; var isPaused: Bool; mutating func handle(_ event: Event) -> [Command] }`

Rules: retry after 0.5, 1, 2, then every 5 seconds. A lost connection removes the virtual display after 10 seconds when another screen is present, and keeps it when none is, because a mini would otherwise be left with no screen at all. `isPaused` is saved, so it survives sleep and a restart of the app.

- [ ] **Step 1: Write the failing tests**

```swift
func testTrustedReceiverConnectsByItself()
func testUntrustedReceiverWaitsForAClick()
func testDisconnectPausesThroughSleepAndCablePull() {
    var p = ConnectionPolicy()
    _ = p.handle(.found(id: "a", trusted: true)); _ = p.handle(.connected)
    _ = p.handle(.userDisconnect)
    XCTAssertFalse(p.handle(.woke).contains(.connect(id: "a")))
    _ = p.handle(.lost)
    XCTAssertFalse(p.handle(.found(id: "a", trusted: true)).contains(.connect(id: "a")))
    XCTAssertTrue(p.handle(.userConnect(id: "a")).contains(.connect(id: "a")))
    XCTAssertFalse(p.isPaused)
}
func testRetryDelays()                    // 0.5, 1, 2, 5, 5 and back to 0.5 after .connected
func testLostConnectionRemovesDisplayAfterTenSeconds()   // .otherScreens(present: true), .lost gives .removeDisplay(after: 10)
func testLostConnectionKeepsDisplayWhenItIsTheOnlyOne()  // .otherScreens(present: false), .lost gives .keepDisplay
func testUnpluggingTheOtherScreenCancelsRemoval()        // .lost, then .otherScreens(present: false) gives .keepDisplay
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter ConnectionPolicyTests`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Both sides send `heartbeat` every second and drop the connection after 3 seconds of silence. On every new connection, reset the decoder and call `FramePacer.reset(all:)`, so the first frame is a keyframe.
- [ ] **Step 4:** Sender menu (`MenuBarExtra`): one row per found iMac with its state, **Connect** or **Disconnect**, **Forget this iMac**, **Open at login** (`SMAppService.mainApp`), **Quit**. With no direct cable: "No cable connection found. Check Thunderbolt Bridge in Network settings."
- [ ] **Step 5:** Receiver menu: the connected computer's name, **Disconnect**, **Forget…**, **Open at login**, **Quit**. Here **Open at login** is a login agent (`SMAppService.agent`) with `KeepAlive` set to `SuccessfulExit: false`, so launchd also opens the app again after a crash. A second copy exits at once with code 0. If the screen is not at 2560 x 1440, add "Set this iMac's display to Default for a sharp picture."
- [ ] **Step 6:** Check: pull and replug the cable 20 times. Expected: each reconnect takes under 5 seconds, no crash, windows stay in place when the cable returns within 10 seconds, windows move to another screen when it doesn't and one is present, and the iMac shows its own desktop while unplugged.
- [ ] **Step 7:** Commit: `git commit -am "Add auto-connect and menu bar apps"`

### Task 10: Lock screen, sleep and wake

**Files:**
- Create: `Sender/PowerState.swift`, `Receiver/ScreenPower.swift`
- Modify: `Sender/StreamSender.swift`, `Sender/ScreenCapture.swift`, `Receiver/StreamReceiver.swift`

**Interfaces:**
- Produces: `status` message payload, JSON: `{"screen": "active" | "locked" | "asleep"}`

- [ ] **Step 1:** Sender: watch `com.apple.screenIsLocked` and `com.apple.screenIsUnlocked` (`DistributedNotificationCenter`), and `screensDidSleep` and `screensDidWake` (`NSWorkspace`). Send `status` on each change.
- [ ] **Step 2:** Sender: while locked, connected and on mains power, hold `kIOPMAssertionTypePreventUserIdleDisplaySleep` for 10 minutes (`UserDefaults` key `lockedDisplayMinutes`), then release it. Release it at once when the charger is unplugged (`IOPSNotificationCreateRunLoopSource`), so battery use follows macOS's own sleep times. A Mac without a battery always counts as on mains power. In one published test, capture stopped about a minute after locking without this.
- [ ] **Step 3:** Sender: when capture stops because the display slept, keep the connection and the virtual display. Restart capture on `screensDidWake` and send a keyframe.
- [ ] **Step 4:** Receiver: hold the display awake while `active` or `locked`. On `asleep`, release that and run `/usr/bin/pmset displaysleepnow`. On `active` or `locked` after sleep, call `IOPMAssertionDeclareUserActivity` to wake the screen.
- [ ] **Step 5:** Receiver: hold `kIOPMAssertionTypePreventUserIdleSystemSleep` while a direct cable is present, so the iMac can still answer when only its screen is off.
- [ ] **Step 6:** Check each and record the result in `docs/measurements.md`:
  - Lock with Control-Command-Q: the lock screen shows on the iMac, the password dots appear while typing, and unlocking returns the desktop.
  - Leave it locked with `lockedDisplayMinutes` set to 2: both screens go dark, and a key on the sending Mac brings the lock screen back.
  - Put the Mac to sleep and wake it: connected again in under 5 seconds.
  - MacBook: close the lid for a minute, then open it: connected again in under 5 seconds.
  - MacBook: unplug the charger while locked: the display assertion is gone from `pmset -g assertions`.
  - MacBook: closed lid, on the charger, with an external keyboard and mouse: record whether the iMac picture stays for 10 minutes. This is a finding, not a pass or fail. If the MacBook sleeps, write "lid open only" in the README and add no workaround.
- [ ] **Step 7:** Commit: `git commit -am "Handle lock screen, sleep and wake"`

### Task 11: Brightness

**Files:**
- Create: `CableCore/Sources/CableCore/BrightnessDefaults.swift`, `BrightnessMessage.swift`, `BrightnessPolicy.swift`, `BrightnessKeyRouter.swift` (same folder), `Shared/PanelBrightness.swift`, `Sender/BrightnessSource.swift`, `Sender/BrightnessKeys.swift`, `Sender/BrightnessSetupWindow.swift`, `Receiver/BrightnessControl.swift`, `Receiver/BrightnessIndicator.swift`
- Modify: `project.yml`, `Sender/StreamSender.swift`, `Sender/SenderApp.swift`, `Receiver/StreamReceiver.swift`, `Receiver/ReceiverApp.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/BrightnessMessageTests.swift`, `BrightnessPolicyTests.swift`, `BrightnessKeyRouterTests.swift`

**Interfaces:**
- Consumes: `Message`, `WireError`, `VirtualDisplay.displayID`, the `status` message from Task 10
- Produces:
  - `enum BrightnessMessage: Equatable { enum Automatic: String { case on, off, unknown }; enum Following: String { case none, following, failed, paused }; case source(level: Double, byKey: Bool), noSource, step(count: Int, fine: Bool), showSettings, state(automatic: Automatic, following: Following); func encoded() -> Data; init(decoding: Data) throws }`
  - `enum BrightnessDefaults { static let followMacBook = false }`
  - `struct BrightnessPolicy { enum Event { case source(level: Double, byKey: Bool), noSource, automatic(isOn: Bool), switchFailed, step(count: Int, fine: Bool, current: Double), changedOnIMac(level: Double), disconnected }; enum Command: Equatable { case save, setAutomatic(Bool), askUser, ease(to: Double, over: TimeInterval), show(Double), restore, forget }; var following: BrightnessMessage.Following { get }; private(set) var offset: Double; init(offset: Double = 0, automaticIsOn: Bool); mutating func handle(_ event: Event) -> [Command] }`
  - `struct BrightnessKeyRouter { enum Key { case up, down }; enum Modifiers { case none, shiftOption, other }; enum Decision: Equatable { case pass, passFromMacBook, step(count: Int, fine: Bool), swallow }; mutating func keyDown(_ key: Key, isRepeat: Bool, modifiers: Modifiers, pointerOnIMac: Bool) -> Decision; mutating func keyUp(_ key: Key) -> Decision }`
  - `enum PanelBrightness { static func builtInDisplay() -> CGDirectDisplayID?; static func level(_ id: CGDirectDisplayID) -> Double?; static func setLevel(_ level: Double, _ id: CGDirectDisplayID) -> Bool; static func isAutomatic(_ id: CGDirectDisplayID) -> Bool?; static func setAutomatic(_ on: Bool, _ id: CGDirectDisplayID) -> Bool; static func observe(_ id: CGDirectDisplayID, _ changed: @escaping (Double) -> Void) -> Bool; static func stopObserving(_ id: CGDirectDisplayID) }`

A level is the position of macOS's own brightness slider, from 0 to 1. Message type `brightness` carries JSON with sorted keys, accepted only after `start`:

| Message | From | Sent when |
|---|---|---|
| `{"byKey":false,"kind":"source","level":0.62}` | Mac | Following is on, and the MacBook's own screen changed. Also once when following is turned on, and after connecting and waking. `byKey` is true when a brightness key caused it |
| `{"kind":"noSource"}` | Mac | Following is off, or there is no built-in screen that is on: a mini, a closed lid, or a later Linux PC. Sent once after connecting and when this becomes true |
| `{"count":1,"fine":false,"kind":"step"}` | Mac | A brightness key was pressed with the pointer on the iMac. `count` is 1 or -1. Sent whether following is on or off |
| `{"kind":"showSettings"}` | Mac | You clicked **Show the iMac's display settings** |
| `{"automatic":"off","following":"following","kind":"state"}` | iMac | Once after connecting, and when either value changes. `automatic` is `on`, `off`, or `unknown` when it can't be read. `following` is `none`, `following`, `failed` when automatic brightness couldn't be switched off, or `paused` when it was turned on by hand |

A level outside 0 to 1, a `count` other than 1 or -1, or an unknown `kind`, `automatic` or `following` is `WireError.malformed`.

The setting is on the sender, which simply sends no levels while it is off. What the iMac does with them is decided on the iMac, in `BrightnessPolicy`, so a Linux sender can use the same messages. Rules:

- A `source` starts following. If the iMac's automatic brightness is off already, `save` and an ease to the target come at once.
- If it is on, `save` notes the iMac's level and automatic setting, then `setAutomatic(false)` switches it off. The ease comes only after `automatic(isOn: false)` confirms it.
- `switchFailed` gives `forget` and `askUser`, and `following` becomes `failed`. If you then turn it off by hand, `automatic(isOn: false)` starts following.
- `automatic(isOn: true)` while following means you turned it on yourself. It gives `forget`, and `following` becomes `paused`. The app does not switch it off again until a `noSource` and a new `source` arrive.
- A `source` that arrives while switching, `failed` or `paused` is remembered and gives no command. `unknown` counts as off, because nothing could be put back.
- Target = the MacBook's level + `offset`, kept between 1/16 and 1, with an ease of 1 second.
- `source` with `byKey` true while already following changes `offset` instead of the target, so the iMac stays as it is.
- `step` while following moves the target by 1/16, or 1/64 when `fine`, over 0.1 seconds, and shows the indicator. `offset` is then worked out again from the new target, so a key works at once even at the top or bottom.
- `step` while not following moves the iMac's current level the same way and leaves `offset` alone.
- `changedOnIMac` while following becomes the new target and `offset`, with no command.
- `noSource` ends following and the level stays. If the app had switched automatic brightness off, it gives `setAutomatic(true)` and `forget`.
- If it was off from the start, the saved level is kept for the disconnect. `forget` drops it when you then choose a level with a key or on the iMac, or turn automatic brightness on.
- `disconnected` gives `restore` if anything is still saved, also in the middle of switching, and nothing otherwise.

- [ ] **Step 1: Write the failing tests**

```swift
func testFollowingIsOffByDefault() { XCTAssertFalse(BrightnessDefaults.followMacBook) }
func testKeysWorkWithoutFollowing() {                // and automatic brightness is never touched
    var p = BrightnessPolicy(automaticIsOn: true)
    XCTAssertEqual(p.handle(.noSource), [])
    XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.5)), [.ease(to: 0.5625, over: 0.1), .show(0.5625)])
    XCTAssertEqual(p.offset, 0)
    XCTAssertEqual(p.handle(.disconnected), [])
}
func testFollowingStartsWithTheMacBooksLevel() {
    var p = BrightnessPolicy(automaticIsOn: false)
    XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .ease(to: 0.5, over: 1)])
}
func testFollowingSwitchesAutomaticOffFirst() {
    var p = BrightnessPolicy(automaticIsOn: true)
    XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.save, .setAutomatic(false)])
    XCTAssertEqual(p.handle(.source(level: 0.6, byKey: false)), [])
    XCTAssertEqual(p.handle(.automatic(isOn: false)), [.ease(to: 0.6, over: 1)])
    XCTAssertEqual(p.handle(.disconnected), [.restore])
}
func testFailedSwitchAsksAndThenStartsByHand() {
    var p = BrightnessPolicy(automaticIsOn: true)
    _ = p.handle(.source(level: 0.5, byKey: false))
    XCTAssertEqual(p.handle(.switchFailed), [.forget, .askUser])
    XCTAssertEqual(p.following, .failed)
    XCTAssertEqual(p.handle(.source(level: 0.4, byKey: false)), [])
    XCTAssertEqual(p.handle(.automatic(isOn: false)), [.save, .ease(to: 0.4, over: 1)])
}
func testTurnedOnByHandPausesAndIsNotFought()     // following, automatic on: [.forget], .paused; source: []; disconnected: []
func testNoSourceThenSourceResumesAfterPause()    // [.save, .setAutomatic(false)]
func testClosedLidGivesAutomaticBack()            // switched off by the app, noSource: [.setAutomatic(true), .forget]; source: [.save, .setAutomatic(false)]
func testCablePulledWhileSwitchingRestores()      // source with automatic on, disconnected: [.restore]
func testKeyStepStaysWhenTheRoomGetsDarker() {
    var p = BrightnessPolicy(automaticIsOn: false)
    _ = p.handle(.source(level: 0.5, byKey: false))
    XCTAssertEqual(p.handle(.step(count: 1, fine: false, current: 0.5)), [.ease(to: 0.5625, over: 0.1), .show(0.5625)])
    XCTAssertEqual(p.handle(.source(level: 0.25, byKey: false)), [.ease(to: 0.3125, over: 1)])
}
func testKeyDownWorksAtOnceAfterManyKeyUps()      // source 0.9, five steps up, one down: ease to 0.9375
func testMacBookKeyLeavesTheIMacAlone() {
    var p = BrightnessPolicy(automaticIsOn: false)
    _ = p.handle(.source(level: 0.5, byKey: false))
    XCTAssertEqual(p.handle(.source(level: 0.75, byKey: true)), [])
    XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.ease(to: 0.25, over: 1)])
}
func testNeverBelowOneStep()                      // source 0: ease to 0.0625
func testChangeOnTheIMacBecomesTheOffset()        // source 0.5, changedOnIMac 0.75, source 0.25: ease to 0.5
func testClosedLidKeepsTheLevel()                 // automatic off from the start: source, noSource: []
func testOpenedLidFollowsAgain()                  // source 0.5, noSource, source 0.25: [.ease(to: 0.25, over: 1)], no second save
func testDisconnectRestoresOnce()                 // source, disconnected: [.restore]; disconnected again: []
func testLevelChosenAfterFollowingStays()         // source, noSource, step: [.forget, .ease, .show]; disconnected: []
func testMessagesRoundTrip()                      // all five kinds
func testBadMessagesThrow()                       // level 1.5, level -0.1, count 40, unknown kind, automatic "maybe", not JSON
func testPressOnTheIMacIsSwallowedToTheEnd() {
    var r = BrightnessKeyRouter()
    XCTAssertEqual(r.keyDown(.up, isRepeat: false, modifiers: .none, pointerOnIMac: true), .step(count: 1, fine: false))
    XCTAssertEqual(r.keyDown(.up, isRepeat: true, modifiers: .none, pointerOnIMac: false), .step(count: 1, fine: false))
    XCTAssertEqual(r.keyUp(.up), .swallow)
}
func testPressOnTheMacBookPassesToTheEnd()        // pointer moves to the iMac while held: passFromMacBook, then pass on keyUp
func testShiftOptionIsAFineStep()
func testOtherModifiersPass()                     // macOS uses Option or Control with these keys for other things
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "BrightnessMessageTests|BrightnessPolicyTests|BrightnessKeyRouterTests"`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Implement `PanelBrightness` with `dlopen` on `/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices` and `dlsym` for `DisplayServicesGetBrightness`, `SetBrightness`, `CanChangeBrightness`, `HasAmbientLightCompensation`, `AmbientLightCompensationEnabled`, `EnableAmbientLightCompensation`, `RegisterForBrightnessChangeNotifications` and `UnregisterForBrightnessChangeNotifications` (all with the `DisplayServices` prefix). Get, set, enabled, enable, register and unregister return 0 on success. The change callback is a `CFNotificationCallback` whose `userInfo` holds the level under `value`. If one is missing, the matching function returns `nil` or `false`, and the apps run without that part. Declarations to compare with, both MIT: `Lunar/DDC/Lunar-Bridging-Header.h` in Lunar and `MonitorControl/Support/Bridging-Header.h` in MonitorControl. Don't copy from DisplayDeck, which has no licence that I could find.
- [ ] **Step 4 (needs both Macs, do this before the rest):** first run `scripts/imac-auto-brightness-test.sh` on the iMac, which needs no build. Expected: `PASS`. If it prints `FAIL`, following uses the instructions of Step 9 only. Then add a `--brightness-test` flag to each app.
  - Sender: for 60 seconds, print the time, the level and whether a message or a once-a-second check found the change. Also print each brightness key event with its type and code. Write the event tap of Step 6 now for this, and allow Accessibility. Cover the MacBook's light sensor, beside its camera, for 10 seconds, then press both keys on the built-in keyboard and on any external one.
  - Receiver: through `BrightnessControl` (Step 8), written now: print the level and whether automatic brightness is on, once a second. Ease to one step above and one step below the present level, then back. Run it twice, with the iMac's automatic brightness on and off.
  - Expected: covering the sensor gives changing levels, and the iMac moves without visible steps both times. The printed automatic state follows the switch in System Settings. With automatic on, wait 5 minutes and check that macOS still adapts normally.
  - Record all of it in `docs/measurements.md`. If the sensor changes nothing, leave following out and keep the keys. If the switch works but System Settings doesn't show it, or automatic brightness doesn't adapt again afterwards, treat it as a `FAIL`. If the iMac's level can't be set, stop and report. Don't work around either.
- [ ] **Step 5:** `BrightnessSource`, active only while following is on: watch the built-in screen with `PanelBrightness.observe`, plus a check once a second in case a message is missed. Send at most 20 levels a second, always the newest. Mark a change `byKey` during the second after `passFromMacBook`. Send `noSource` when the built-in screen leaves the active display list or `AppleClamshellState` on `IOPMrootDomain` becomes true. Hold back a level below 0.02 for one second first, because a closing lid can report 0 before macOS says it is closed. Send nothing while `status` is `asleep`, and the current state after waking.
- [ ] **Step 6:** `BrightnessKeys`: a `CGEvent` tap at `.cgSessionEventTap`, `.headInsertEventTap`, `.defaultTap`, for system-defined events only (type 14, subtype 8, key codes `NX_KEYTYPE_BRIGHTNESS_UP` and `NX_KEYTYPE_BRIGHTNESS_DOWN`). Add `keyDown` and `keyUp` for codes 144 and 145 only if Step 4 showed that a keyboard sends those, because that means seeing every key typed. The pointer is on the iMac when `NSEvent.mouseLocation` is inside the `NSScreen` of `VirtualDisplay.displayID`. Return `nil` from the tap for `step` and `swallow`, and do the sending outside the callback. Turn the tap on again after `.tapDisabledByTimeout`.
- [ ] **Step 7:** The tap needs the Accessibility permission. Ask once, after the first connection, with `AXIsProcessTrustedWithOptions`. While it is missing, show **Allow brightness keys…** in the sender's menu, which opens that settings page. Keep the tap only while connected, and check `AXIsProcessTrusted()` every second: remove the tap as soon as it is false. A report to Apple describes the keyboard and mouse freezing when the permission is taken from an app whose tap is still on.
- [ ] **Step 8:** `BrightnessControl` carries out the policy's commands on the iMac:
  - `save`: write the present level and automatic setting to `UserDefaults` before anything is changed. `forget` deletes them.
  - `setAutomatic(false)`: switch, then read the setting back at once and after one second. Pass `automatic(isOn: false)` when it reads off. Pass `switchFailed` when the call doesn't return 0 or it still reads on after that second. Call `setAutomatic(true)` just before, so that a late switch can't leave it off.
  - `setAutomatic(true)`: switch and read back. Until it reads on, keep a note on disk, so that the next start tries again, and show "Turn on automatic brightness in Display settings" in the receiver's menu.
  - `askUser`: only sends `state` with `failed`. The instructions are on the sender.
  - `ease`: a 60 Hz timer from the present level, restarted from there when a new target arrives.
  - `restore`: ease to the saved level over half a second, then set automatic brightness to its saved state, then delete both. This order matters: another app's authors note that macOS otherwise keeps the restored level as if you had chosen it.
  - When the app starts and something is still saved, restore it before listening. Do the same, without easing, on quit and on `SIGTERM`.
  - Read the automatic setting once a second. Pass each change that the app didn't make to the policy, and send `state`.
  - Report a level that differs by more than 0.02 from the last one set, while no ease is running, as `changedOnIMac`.
  - Keep `offset` per sender, under its public key.
- [ ] **Step 9:** The setting and its instructions:
  - Sender's menu: **Follow the MacBook's brightness**, a checkmark that starts from `BrightnessDefaults.followMacBook`. On a Mac without a built-in screen it is greyed out. While it is on, the line under it depends on the newest `state`:
    - `failed`: "Turn off automatic brightness on the iMac". A click opens the window below.
    - `paused`: "Paused: the iMac's automatic brightness was turned on. Click to follow again." A click sends `noSource`, then `source`.
  - `BrightnessSetupWindow` is the fallback. It opens on the Mac's own screen when `following` becomes `failed`, or when `automatic` is `unknown` as following starts. Text: "Lendlight couldn't turn off the iMac's automatic brightness. On the iMac, open System Settings, choose Displays, and turn off “Automatically adjust brightness”. Otherwise both Macs would try to set the iMac's brightness." Buttons: **Show the iMac's display settings** and **Not now**. It closes by itself when `automatic` becomes `off`. On `unknown`, it adds "Lendlight can't check this setting" and a **Done** button.
  - Turning the setting off sends `noSource`. If the iMac's automatic brightness was turned off by hand through the window, the menu then shows once: "You can turn the iMac's automatic brightness on again."
  - Receiver, on `showSettings`: hide the picture window, open the Displays page of System Settings, and float a small **Back to {name}** button. The picture returns on that button, or when automatic brightness goes off.
  - `StreamReceiver` passes `disconnected` to the policy at once after `goodbye` or a Disconnect click, and 10 seconds after a lost connection unless the same sender comes back. If another sender connects within those 10 seconds, pass `disconnected` first.
- [ ] **Step 10:** `BrightnessIndicator`: a sun symbol and 16 segments, low in the middle of the iMac's screen, for one second after `show`. Draw it in its own layer above the picture, so that `--verify` still prints `match`.
- [ ] **Step 11:** Check each and record the result in `docs/measurements.md`:
  - New installation, nothing changed in settings: the iMac keeps adapting by itself, its automatic setting is never touched, and no `source` is sent. Check this with the mini too.
  - Following off, pointer on the iMac, both keys, pressed and held: the iMac moves within 0.2 seconds and shows the indicator, and the MacBook's level does not change. Repeat with the iMac's automatic brightness on and off, and on the mini with an external keyboard.
  - Turn following on with the iMac's automatic brightness on: it goes off by itself, System Settings on the iMac shows that, and the iMac eases to the MacBook's level. Turn following off: it is on again, and the iMac adapts to the room.
  - Fallback, with a debug flag that makes `setAutomatic` fail: the instructions open and the iMac doesn't follow. The button brings up the iMac's Displays page. Turn the switch off there: the picture returns and following starts, without another click.
  - While following, turn the iMac's automatic brightness on by hand: following pauses within 2 seconds, the menu says why, and the switch stays on. Click the line: following starts again.
  - Following: shine a light on the MacBook's sensor, then cover it. The iMac follows within 2 seconds, with no jump or flicker.
  - Following: put both screens side by side at 25%, 50%, 75% and 100% with a white window. Record whether they look alike.
  - Following, pointer on the MacBook, both keys: the iMac does not change.
  - Following: set the iMac two steps brighter, cover the sensor, then disconnect and reconnect. The difference is still there.
  - Following: note the iMac's level and automatic setting before connecting, once with the setting on and once off. Both are back after Disconnect, after pulling the cable for 15 seconds, after quitting the iMac app, and within 15 seconds of `kill -9` on it.
  - Following: close the MacBook's lid. The iMac does not go dark, and its automatic brightness is on again if it was on before.
  - Turn the Accessibility permission off while connected, with a remote login open in case input stops. Keyboard and mouse still work, and the iMac still follows.
  - Lock the Mac and press the keys. This is a finding, not a pass or fail.
- [ ] **Step 12:** Add the five messages to `docs/PROTOCOL.md`. Commit: `git commit -am "Add brightness keys and optional following"`

### Task 12: Final checks

**Files:**
- Create: `scripts/check-brightness.sh`
- Modify: `README.md`, `docs/measurements.md`

- [ ] **Step 1:** `check-brightness.sh` fails if, in `Sender`, `Receiver`, `Shared` or `CableCore/Sources`, any of these is found: `DisplayServices` outside `Shared/PanelBrightness.swift`; `PanelBrightness.setLevel` or `PanelBrightness.setAutomatic` outside `Receiver/BrightnessControl.swift`; `IODisplaySetFloatParameter` or `CoreDisplay_Display_SetUserBrightness` anywhere. Run it. Expected: exit code 0.
- [ ] **Step 2:** Brightness check, with the iMac's slider at about 40% first. Connect, disconnect and reconnect five times with following off. Expected: the slider never moves by itself, apart from macOS's own automatic changes. Repeat with following on, once with the iMac's automatic brightness on before connecting and once off. Expected: the iMac only eases to the MacBook's level plus your adjustment, never to 100% on the way, and has its earlier level and automatic setting back after each disconnect.
- [ ] **Step 3:** Color check: show the same Display P3 test image on the iMac's own desktop and through the app, and compare with Digital Color Meter in "Display native values". Expected: each channel within 1. If the virtual display has no P3 setting, record the difference and switch capture to sRGB.
- [ ] **Step 4:** Eight-hour run with `--verify` on. Expected: only `match`, no steady growth in memory in either app, and the same delay at the end as at the start.
- [ ] **Step 5:** Repeat the checks of Tasks 6 to 11 on the other Mac, so both the MacBook and the mini are covered. On the mini, also check it with no monitor attached: restart, log in by typing the password unseen, and the desktop appears on the iMac within 15 seconds without a click.
- [ ] **Step 6:** Fill in every target from the spec's "How we'll know it works" table with the measured value and pass or fail, one column per Mac.
- [ ] **Step 7:** Complete `README.md`: install, permissions (including Accessibility, for the brightness keys only), how brightness behaves on each Mac, the monthly Screen Recording prompt, where the login screen shows on each Mac, the closed-lid result, extra battery use, and protected video showing black. Commit.

---

## How to start

Clone the `lendlight` repository, which already holds this plan and the design. It is private for now. Make it public before the building starts, so that automated Mac tests are free. Use a Mac with Xcode if you can. Without one, Claude Code can still write the shared code and let GitHub's Macs run the tests.

The superpowers plugin must be installed in Claude Code. Work in separate sessions, so each starts with a clear head.

**Session 1, deeper design.** Say:

> Use superpowers:brainstorming. Read docs/superpowers/specs/2026-12-27-lendlight-design.md and docs/superpowers/plans/2026-12-27-lendlight-plan.md. The scope, name and GPL-3.0 licence are decided. Challenge the technical design and the open questions at the end of the plan, one at a time, and recommend an answer for each. Update the design file when I approve. Write no code.

**Session 2, final plan.** Say:

> Use superpowers:writing-plans. Update docs/superpowers/plans/2026-12-27-lendlight-plan.md to match the approved design. Keep both gates and the list of work that needs the real Macs.

**Session 3 and later, building.** Say:

> Use superpowers:subagent-driven-development to carry out docs/superpowers/plans/2026-12-27-lendlight-plan.md, Milestone 1 only. Stop at Gate 1 and show me the numbers.

Repeat for each milestone, and stop at Gate 2 too. With no Macs at hand for testing, replace "Milestone 1 only" with "only the work listed for no Macs at hand", and ask for a list of what is still untested.

## Open questions for the deeper design

1. **Change list:** does ScreenCaptureKit report tight changed areas on a virtual display, or must every frame be compared?
2. **Switching formats:** how long does the change between full and reduced color take, and does it drop frames? The other choice is two capture streams.
3. **P3 color:** can the virtual display carry the iMac's P3 range? If not, is standard color good enough?
4. **Cursor:** should the pointer be sent separately, so it stays quick when the link is full?
5. **Network:** is one TCP connection enough for 11 Gbit/s, or are several needed?
6. **GPU cost:** how much of TargetBridge's load is encoding, and how much is drawing the desktop? This decides whether Gate 2 can pass.
7. **Frame timing:** the two Macs' screens refresh at slightly different moments. Show frames at once, or hold one back for smoothness?
8. **Releases:** sign and notarize the free download with the paid Apple developer account, or ask users to build it or allow it by hand?
9. **Same slider, same look:** do the MacBook and the iMac look equally bright at the same level? If not, is your own adjustment enough, or should the app translate levels with a small curve?
10. **Taking the slider for the sensor:** macOS doesn't say what changed the MacBook's level, so dragging its slider also moves the iMac. Is that what you want?
11. **Keys with the iMac's automatic brightness on:** does macOS treat a level set by Lendlight like a press of its own keys, and keep adapting from there? Task 11 step 4 looks for this.
12. **Putting automatic brightness back:** after hours of following, should the iMac return to its old level first, as planned, or go straight to what its own sensor suggests?
