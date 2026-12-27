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
- Neither app may contain brightness code. `DisplayServices`, `IODisplaySetFloatParameter` and `CoreDisplay_Display_SetUserBrightness` must never appear in the source.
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

## What needs the real Macs

| Work | Needs |
|---|---|
| All `swift test` steps, and building the apps | Any Mac with Xcode, including a rented or cloud one |
| Task 3 steps 4 and 5, gate 1 | The sending Mac, the iMac and the cable |
| Tasks 5 and 6, gate 2 | The same, plus TargetBridge |
| Checks on two Macs in Tasks 7 to 11 | The same, repeated on the MacBook and the mini in Task 11 |

With no Macs at hand, do only Task 1, Task 2, Task 3 steps 1 to 3, Task 4, and steps 1 and 2 of Tasks 6 to 9. In Tasks 6 to 9, leave the remaining steps unchecked. This is shared logic that stays useful even if a gate fails and the design changes. Do not build screens, menus or sleep handling before gate 2 passes.

## Before you start (Tuan)

- [ ] Xcode is installed on the Mac you build on and signed in with your Apple developer account. Note the 10-character Team ID.
- [ ] XcodeGen is installed on the same Mac: `brew install xcodegen`.
- [ ] On the iMac, turn on Remote Login (System Settings > General > Sharing), so builds can be copied over.
- [ ] The Thunderbolt cable connects both Macs, and "Thunderbolt Bridge" shows in Network settings on both.
- [ ] The iMac's display is set to its default size (2560 x 1440), with "Automatically adjust brightness" on.
- [ ] If testing on the MacBook: it is on its charger, using another port, with the lid open and Low Power Mode off.
- [ ] If testing on the mini: a monitor is plugged in, or Screen Sharing is on, for the first setup and for restarts.

## File Structure

```
project.yml                         XcodeGen: Sender, Receiver, linktest
scripts/generate.sh                 runs XcodeGen with DEVELOPMENT_TEAM from .env
scripts/deploy-receiver.sh          builds the Receiver and copies it to the iMac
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
CableCore/Tests/CableCoreTests/     one test file per source file
linktest/main.swift                 command-line speed and delay test
Sender/                             virtual display, capture, menu bar app
Receiver/                           listener, Metal view, approval window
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
- Produces: `enum MessageType: UInt8 { case hello = 1, welcome, proof, decision, frame, ack, heartbeat, requestKeyframe, status, goodbye }`, `struct Message { let type: MessageType; let payload: Data; func encoded() -> Data }`, `struct MessageDecoder { mutating func append(_ data: Data) throws -> [Message]; mutating func reset() }`, `enum WireError: Error { case tooLarge, unknownType, malformed }`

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
- [ ] **Step 5:** Receiver menu: the connected computer's name, **Disconnect**, **Forget…**, **Open at login**, **Quit**. If the screen is not at 2560 x 1440, add "Set this iMac's display to Default for a sharp picture."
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

### Task 11: Final checks

**Files:**
- Create: `README.md`, `scripts/check-no-brightness.sh`
- Modify: `docs/measurements.md`

- [ ] **Step 1:** `check-no-brightness.sh` fails if `grep -rniE "DisplayServices|IODisplaySetFloatParameter|CoreDisplay_Display_SetUserBrightness" Sender Receiver CableCore/Sources` finds anything. Run it. Expected: exit code 0.
- [ ] **Step 2:** Brightness check: with automatic brightness on, set the slider to about 40%, connect, disconnect and reconnect. Expected: the slider does not jump. Cover and uncover the sensor at the top of the iMac. Expected: brightness still adapts.
- [ ] **Step 3:** Color check: show the same Display P3 test image on the iMac's own desktop and through the app, and compare with Digital Color Meter in "Display native values". Expected: each channel within 1. If the virtual display has no P3 setting, record the difference and switch capture to sRGB.
- [ ] **Step 4:** Eight-hour run with `--verify` on. Expected: only `match`, no steady growth in memory in either app, and the same delay at the end as at the start.
- [ ] **Step 5:** Repeat the checks of Tasks 6 to 10 on the other Mac, so both the MacBook and the mini are covered. On the mini, also check it with no monitor attached: restart, log in by typing the password unseen, and the desktop appears on the iMac within 15 seconds without a click.
- [ ] **Step 6:** Fill in every target from the spec's "How we'll know it works" table with the measured value and pass or fail, one column per Mac.
- [ ] **Step 7:** Write `README.md`: install, permissions, the monthly Screen Recording prompt, where the login screen shows on each Mac, the closed-lid result, extra battery use, and protected video showing black. Commit.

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
