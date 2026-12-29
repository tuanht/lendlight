# Lendlight Implementation Plan

> **State on December 29, 2026:** all planned code is written. Many boxes below were never ticked, so they don't show what is open. The checks that are still open stand in the table "Targets of the design" in [measurements](../../measurements.md).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Two Mac apps that make a 2019 iMac 5K a display for an M1 MacBook Pro or an M1 Mac mini over one Thunderbolt cable, with no video encoding. With the display disconnected, the sending Mac's keyboard and trackpad control the iMac's own desktop.

**Architecture:** The sender (the MacBook or the mini) creates a virtual 5K display, captures it with ScreenCaptureKit, and sends only changed 64-pixel tiles, LZ4-compressed, over TCP. The receiver (iMac) patches those tiles into one Metal texture and draws it full screen. The virtual display lists the iMac's five sizes, so they can be chosen in the sending Mac's System Settings. Input is caught with an event tap on the sender and posted as finished events on the iMac, over the same connection and never while a picture is sent. All logic that needs no screen lives in a tested Swift package, `CableCore`, and the wire format holds nothing Mac-only.

**Tech Stack:** Swift 5.9 or later, Xcode 16 or later, XcodeGen, Network, ScreenCaptureKit, Metal, Compression, CryptoKit, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-27-lendlight-design.md`, and `docs/superpowers/specs/2026-12-28-lendlight-ui-design.md` for everything visible (“the UI design”)

**UI plan:** `docs/superpowers/plans/2026-12-28-lendlight-ui-plan.md`. Its Tasks U1 to U7 are carried out inside Tasks 8 to 12, as its table says. Where it replaces a step here, the step says so.

This plan covers version 1 only. The Linux sender (phase 2) gets its own plan after version 1 works.

## Global Constraints

- Sender: macOS 14.0 or later, arm64. Receiver: macOS 13.0 or later, built universal so it runs on the Intel iMac.
- Apple frameworks only in the apps. XcodeGen is a build tool, not a dependency.
- Lendlight is free and licensed under GPL-3.0. The repository stays private until Tuan makes it public. Never push without asking Tuan first.
- Code may be reused from OpenDisplay (GPL-3.0, Copyright 2026 Philip Poloczek) and TargetBridge (MIT, Copyright 2026 Marco Caciotti). Keep their copyright notices, name the source file and commit in a comment at the top of each reused file, say what was changed, and list it in `THIRD_PARTY.md`.
- Reuse small, whole files that fit a task's interface, not large parts of either app. Never reuse TargetBridge's brightness code.
- Brightness goes through one file, `Shared/PanelBrightness.swift`, which loads Apple's private `DisplayServices` functions while the app runs. Only `Receiver/BrightnessControl.swift` may set a level or switch automatic brightness, and only on the iMac's built-in screen. Never use `IODisplaySetFloatParameter` or `CoreDisplay_Display_SetUserBrightness`.
- Never send or set a brightness level that is written in the code. Every level comes from the MacBook's own screen, a key press, or the iMac's saved level.
- Switch the iMac's automatic brightness only to start or end following. Write its earlier state to disk first, and always put it back. While following is off, never touch it.
- Following the MacBook is off by default. That default stands once, as `BrightnessDefaults.followMacBook = false` in `CableCore`.
- Write no brightness code before Gate 3 passes, except the pure rules in Task 11 steps 1 and 2.
- Write no code that catches or plays input before Gate 3 passes, except the pure rules in Task 12 steps 1 and 2 and Task 13 steps 1 and 2.
- Input is shared only while the display is off. The two never run together.
- Send finished events, never raw touches. Movement carries the sender's own acceleration, and scrolling its own momentum. Never accelerate, smooth, merge or delay them on either Mac.
- Accept input only from a sender whose key was approved for input, in input mode, and sealed as Task 12 describes. Never log keys, on either Mac.
- Sharing starts on once the iMac has allowed it. That default stands once, as `InputDefaults.share = true` in `CableCore`.
- Don't copy code from teleport (GPL-2.0) or Mac Mouse Fix (its own licence, which adds conditions). lan-mouse (GPL-3.0) and GlassPad (MIT) may be reused under the rules above.
- Virtual display: five Retina sizes at 60 Hz, 2560 x 1440 points (5120 x 2880 pixels) by default, extending any other screen and never mirroring it. On a mini it may be the only screen. The sizes stand once, in `DisplaySizes`.
- The size is chosen in System Settings. Never put a size back except in the 5 seconds after the display appears, the Mac wakes or the set of screens changes. OpenDisplay does it every 2 seconds, so don't copy that loop.
- From Task 14 on, never send more pixels than the iMac's panel has, and never enlarge on the sending Mac.
- Give the virtual display Lendlight's own identity numbers, never Apple's (vendor `0x610`), and write no display settings file into `/Library/Displays`.
- One sender build serves both Macs. Decide by what is present (another screen, a battery), never by model name.
- Native 2560 x 1440 and daily use come first, 2048 x 1152 second. All scaled sizes stay until Tuan has tested them on the iMac in Task 14.
- Ask Tuan before anything that needs a password or a click, on either Mac. That includes the first signed build, `sudo`, permissions and firewall questions.
- Each commit step means: `git add` the files the task names, then commit. `git commit -am` alone leaves new files out.
- Never change the Mac's system sleep settings, such as `pmset disablesleep`.
- Wire format: little-endian, no Apple-only encodings. Use `COMPRESSION_LZ4_RAW`, never `COMPRESSION_LZ4`, because the latter adds Apple's own framing.
- Listen and connect on direct cables only, never on Wi-Fi. Wi-Fi is left out by its interface type, not only by its addresses.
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
10. **The cable is pulled, or the sending app is killed, while a key or button is held on the iMac:** it is released there within half a second, and the sending Mac has its keyboard and trackpad back. If the iMac app itself is killed, the key is released when that app opens again. (Task 12)
11. **Command is held while the pointer crosses to the other Mac:** no Command stays pressed on either. (Task 12)
12. **A password field is active on the MacBook when you switch to the iMac:** the keys reach the iMac, or you're told why not. They never silently go into the MacBook. (Task 12)
13. **A flick is still running out when you switch back:** scrolling on the iMac ends, and doesn't go on in the MacBook's window. (Task 12)
14. **A swipe between spaces is cut off halfway:** the iMac's desktop doesn't stay stuck between two spaces. (Task 13)
15. **A size is picked in System Settings while a frame is on its way:** no frame of the old size is drawn into the new picture, and the iMac shows the old picture until the new one is complete. (Task 14)
16. **macOS starts the display in another size after waking:** the chosen size comes back, and a size picked by hand is never undone. (Task 14)
17. **Wi-Fi is on but got no router address:** it has only link-local addresses, like the cable, and is still never used. (Task 1)

## Order

Tasks keep their numbers, but Task 14 comes before Task 11: **1 to 10, 14, 11, 12, 13, 15.** The document is in this order.

| Milestone | Tasks | Ends with |
|---|---|---|
| 1. Cable | 1, 2, 3 | Gate 1: stop and show the numbers |
| 2. Bare picture at 2560 x 1440 | 4, 5, 6 | Gate 2: stop and show the numbers |
| 3. Full color that keeps up | 7 | |
| 4. Daily use | 8 with U1; 9 with U2, U3, U4, U5; 10 with U5 step 7 | Gate 3: Tuan uses it as the normal screen |
| 5. Display sizes | 14 | Tuan decides which scaled sizes stay |
| 6. Brightness | 11 with U6 | |
| 7. Keyboard and trackpad | 12 with U7, 13 | |
| 8. Final checks | 15 | |

## What needs the real Macs

| Work | Needs |
|---|---|
| All `swift test` steps, and building the apps | Any Mac with Xcode, including a rented or cloud one |
| Task 3 steps 4 and 5, gate 1 | The sending Mac, the iMac and the cable |
| Tasks 5 and 6, gate 2 | The same, plus DisplayBridge |
| `scripts/display-sizes-test.sh` | The sending Mac only |
| Checks on two Macs in Tasks 7 to 15 | The same, repeated on the MacBook and the mini in Task 15 |

With no Macs at hand, do only Task 1, Task 2, Task 3 steps 1 to 3, Task 4, and steps 1 and 2 of Tasks 6 to 9 and Tasks 11 to 14. In those tasks, leave the remaining steps unchecked. This is shared logic that stays useful even if a gate fails and the design changes. Do not build screens, menus or sleep handling before gate 2 passes, or brightness control or input sharing before gate 3 passes.

## Before you start (Tuan)

- [x] Xcode is installed on the Mac you build on, with an Apple Development certificate. The Team ID is in `docs/measurements.md`.
- [x] XcodeGen is installed on the same Mac: `brew install xcodegen`.
- [x] On the iMac, turn on Remote Login (System Settings > General > Sharing), so builds can be copied over.
- [x] The Thunderbolt cable connects both Macs, and "Thunderbolt Bridge" shows in Network settings on both.
- [ ] On both Macs, `ipconfig getifaddr bridge0` prints an address that starts with 169.254. If it doesn't, set Thunderbolt Bridge to "Using DHCP" in Network settings and turn off Internet Sharing for it. Lendlight takes no other address for a direct cable.
- [ ] The MacBook can log in to the iMac without a password: `ssh -o BatchMode=yes <iMac address> true` prints nothing. If it fails, run `ssh-copy-id <iMac address>` once and type the iMac's password. The address is in `docs/measurements.md`.
- [ ] Claude Code is started from the Terminal app. macOS lets command-line tools use the local network when they run from Terminal or over SSH. Started from another app, `linktest` can fail with "Network is down" or "No route to host".
- [ ] The iMac's display is set to its default size (2560 x 1440), with "Automatically adjust brightness" on. Lendlight turns it off by itself while following, and back on afterwards.
- [x] `scripts/imac-auto-brightness-test.sh` on the iMac: passed on December 28.
- [x] `scripts/display-sizes-test.sh` on the MacBook: passed on December 28. Run it on the mini too before Task 15.
- [ ] On the MacBook, "Automatically adjust brightness" is on too (System Settings > Displays). Following needs it.
- [ ] If testing on the MacBook: it is on its charger, using another port, with the lid open and Low Power Mode off.
- [ ] For Tasks 12 and 13: note the macOS version of the MacBook. From macOS 27.3, allowing Lendlight to catch keys means choosing **Bypass System Protections** under System & App Protection Override, with much stronger warnings than before.
- [ ] For Tasks 12 and 13: Universal Control is off on both Macs (System Settings > Displays > Advanced), except during the comparison. Both features watch the same screen edge.
- [ ] If testing on the mini: a monitor is plugged in, or Screen Sharing is on, for the first setup and for restarts.

## File Structure

```
project.yml                         XcodeGen: Sender, Receiver, linktest
scripts/generate.sh                 runs XcodeGen with DEVELOPMENT_TEAM from .env
scripts/deploy-receiver.sh          builds the Receiver and copies it to the iMac
scripts/imac-auto-brightness-test.sh  already here: can the iMac's automatic brightness be switched?
scripts/display-sizes-test.sh       already here: does System Settings show the five sizes?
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
  FramePacer.swift                      at most 3 frames in flight
  DisplaySize.swift                     the five sizes
  DisplaySizePolicy.swift               your pick, or macOS starting in another size?
  StreamSize.swift                      how large a picture to send, and where to draw it
  DirectCable.swift                     which network interfaces count
  Identity.swift, Handshake.swift       keys and approval
  ConnectionPolicy.swift                auto-connect and retry rules
  BrightnessDefaults.swift              following the MacBook is off
  BrightnessMessage.swift               levels and key steps on the wire
  BrightnessPolicy.swift                following, your adjustment, restoring
  BrightnessKeyRouter.swift             which key presses belong to the iMac
  InputDefaults.swift                   sharing is on once allowed
  InputEvent.swift, SealedInput.swift   input on the wire, and its encryption
  EdgeCrossing.swift, InputRouter.swift when input changes Macs, and which Mac gets it
  HeldInput.swift, RemotePointer.swift  no stuck keys, and where the pointer is
  KeyMap.swift                          Mac key codes to USB key codes and back
  GesturePhases.swift                   complete pinches and swipes
  FeelReport.swift                      compares movements sent and played
CableCore/Tests/CableCoreTests/     one test file per source file
linktest/main.swift                 command-line speed and delay test
Shared/PanelBrightness.swift        the private brightness functions, used by both apps
Shared/GestureEvent.swift           Apple's private gesture events, used by both apps
(files of the UI)                   listed in the UI plan
Sender/                             virtual display, capture, menu and main window, brightness reading and keys, input capture
Receiver/                           listener, Metal view, menu and main window, approval windows, brightness control, input player
```

---

## Milestone 1: is the cable fast enough?

### Task 1: Project skeleton and direct cable detection

**Files:**
- Create: `project.yml`, `scripts/generate.sh`, `.env.example`, `.gitignore`, `CableCore/Package.swift`, `CableCore/Sources/CableCore/DirectCable.swift`
- Test: `CableCore/Tests/CableCoreTests/DirectCableTests.swift`

**Interfaces:**
- Produces: `struct InterfaceInfo { let name: String; let isUp: Bool; let addresses: [String] }`, `enum DirectCable { static func isDirect(_ i: InterfaceInfo) -> Bool; static func direct(in all: [InterfaceInfo], wiFi: Set<String>) -> [InterfaceInfo]; static func current() -> [InterfaceInfo]; static func networkInterface(for i: InterfaceInfo) -> NWInterface? }`

A direct cable is an interface that is up and has only link-local addresses (`169.254.0.0/16` or `fe80::/10`). A router or DHCP server gives an interface other addresses, so this rule also excludes office and home networks. Wi-Fi without a router address would still pass it, so `direct(in:wiFi:)` drops interfaces named in `wiFi` as well. It lists `bridge` interfaces first, because the Thunderbolt cable is one.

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
func testWiFiWithoutARouterIsNotDirect() {
    let wifi = InterfaceInfo(name: "en0", isUp: true, addresses: ["169.254.7.7", "fe80::1"])
    let cable = InterfaceInfo(name: "bridge0", isUp: true, addresses: ["169.254.10.2"])
    XCTAssertEqual(DirectCable.direct(in: [wifi, cable], wiFi: ["en0"]).map(\.name), ["bridge0"])
}
func testBridgeComesFirst() {
    let other = InterfaceInfo(name: "en7", isUp: true, addresses: ["fe80::2"])
    let cable = InterfaceInfo(name: "bridge0", isUp: true, addresses: ["fe80::1"])
    XCTAssertEqual(DirectCable.direct(in: [other, cable], wiFi: []).map(\.name), ["bridge0", "en7"])
}
func testInterfaceIsFoundByName() {       // every Mac has fe80::1 on lo0
    XCTAssertEqual(DirectCable.networkInterface(for: .init(name: "lo0", isUp: true, addresses: ["127.0.0.1", "fe80::1"]))?.name, "lo0")
}
```

- [ ] **Step 2:** Run `swift test --package-path CableCore`. Expected: fails to compile, `DirectCable` not found.
- [ ] **Step 3:** Implement `DirectCable`. `current()` reads `getifaddrs`, merges addresses by name and strips `%scope` suffixes. It takes the Wi-Fi names from SystemConfiguration (`SCNetworkInterfaceCopyAll`, type `kSCNetworkInterfaceTypeIEEE80211`) and returns `direct(in:wiFi:)`. `networkInterface(for:)` puts the name back on the interface's `fe80` address and returns `IPv6Address("fe80::1%lo0")?.interface`, in this example for `lo0`. Apple has no call that makes an `NWInterface` from a name, and `NWPathMonitor` may leave out an interface without a router. If `testInterfaceIsFoundByName` can't be made to pass, stop and report, because Tasks 3 and 8 depend on it.
- [ ] **Step 4:** Run `swift test --package-path CableCore`. Expected: all pass.
- [ ] **Step 5:** Create `.env` in the working tree you use, with `DEVELOPMENT_TEAM` and `IMAC_HOST` from `docs/measurements.md`, and `.env.example` with the two names and no values. Git ignores `.env`, so every new clone or worktree needs its own. Never commit it. Then write `project.yml` with targets `Sender` (app, macOS 14.0), `Receiver` (app, macOS 13.0, `ARCHS: "arm64 x86_64"`) and `linktest` (tool, macOS 13.0, universal), all using `CableCore`. `Sender` is `arm64` only. Set `ONLY_ACTIVE_ARCH: NO` for all, or a Debug build holds only one architecture. `CODE_SIGN_STYLE: Automatic`, `DEVELOPMENT_TEAM` from `.env`. Both apps set `LSUIElement: true`, `NSLocalNetworkUsageDescription`, and `NSBonjourServices: ["_lendlight._tcp"]`. Each target gets the smallest entry point that links: `Sender/main.swift`, `Receiver/main.swift` and `linktest/main.swift`, which later tasks replace. `.gitignore` covers `.env`, `build/`, `.build/`, `.superpowers/`, `.DS_Store` and `*.xcodeproj`.
- [ ] **Step 6:** Run `scripts/generate.sh`, then for each scheme `xcodebuild -scheme <name> -destination 'generic/platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build`. Expected: `BUILD SUCCEEDED` three times. `lipo -archs` lists `x86_64` and `arm64` for `Receiver` and `linktest`, and only `arm64` for `Sender`. Builds stay unsigned until Tuan allows a signed one; Gate 1 doesn't need it, Task 5 does.
- [ ] **Step 7:** Check that `LICENSE` holds the full GPL-3.0 text, and add an empty `THIRD_PARTY.md`. Add `.github/workflows/test.yml`, which on each push runs `swift test --package-path CableCore` and an unsigned build of both apps (`CODE_SIGNING_ALLOWED=NO`) on a GitHub-hosted macOS runner. It must work without `.env`. Nothing is pushed yet, so note the workflow as untested. Expected after the first push that Tuan allows: the run is green.
- [ ] **Step 8:** Commit: `git commit -m "Add project skeleton and direct cable detection"`

### Task 2: Message framing

**Files:**
- Create: `CableCore/Sources/CableCore/Message.swift`, `CableCore/Sources/CableCore/MessageDecoder.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/MessageTests.swift`

**Interfaces:**
- Produces: `enum MessageType: UInt8 { case hello = 1, welcome, proof, decision, frame, ack, heartbeat, requestKeyframe, status, goodbye, brightness, mode, input }`, `struct Message: Equatable { let type: MessageType; let payload: Data; func encoded() -> Data }`, `struct MessageDecoder { mutating func append(_ data: Data) throws -> [Message]; mutating func reset() }`, `enum WireError: Error { case tooLarge, unknownType, malformed }`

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
- Modify: `linktest/main.swift`, `docs/measurements.md` (already holds the two Macs and the first tests)

**Interfaces:**
- Consumes: `DirectCable.current()` and `networkInterface(for:)`, `Message`, `MessageDecoder`
- Produces: `linktest serve [--sockets]` and `linktest run --seconds <n> [--streams <1 or 4>] [--sockets]`, one stream by default

- [ ] **Step 1:** Implement `serve`: list direct cables, listen with `NWListener` on the first one (`requiredInterface` from `networkInterface(for:)`, `noDelay`), and print the interface name.
- [ ] **Step 2:** Implement `run`: find the server with Bonjour type `_lendlighttest._tcp`, then connect on that same interface. Pinning the interface matters because macOS can route link-local traffic over Wi-Fi. Send 16 MiB messages for `n` seconds each way, then 1,000 small round trips on an idle link and 1,000 under load. The ones under load go over a second connection, or they would only measure the queue of the first. Print Gbit/s each way, plus median and 99th percentile delay in ms. The side that receives measures the speed, by counting payload bytes without putting messages together, so the test measures the cable and not `MessageDecoder`. `--streams 4` splits the same traffic over four connections and prints the total.
- [ ] **Step 3:** Check on one Mac first, with a hidden `--loopback` flag: `linktest serve --loopback` and `linktest run --loopback --seconds 2`. Expected: two speeds and four delays, none zero. Loopback should be above 20 Gbit/s in a Release build. If it isn't, the tool itself may be the limit: add `--sockets`, which moves the same data over plain BSD sockets bound with `IP_BOUND_IF` or `IPV6_BOUND_IF`, and record both results.
- [ ] **Step 4 (needs both Macs):** the main session does this step and the next one itself, not a subagent, because Tuan may have to click. Build Release, copy `linktest` to `$IMAC_HOST` (from `.env`) with `scp` and run `caffeinate -is ./linktest serve` there over SSH, so the iMac stays awake. The iMac's firewall is on: if macOS asks about `linktest`, ask Tuan to click. On the sending Mac, run `linktest run --seconds 30` three times, then once with `--streams 4`. If one connection stays below 11 Gbit/s, run it again with `--sockets` on both sides, and add that option now if step 3 didn't need it. Expected: the interface is a Thunderbolt one, usually `bridge0`, and never the Wi-Fi interface. Then end `serve`.
- [ ] **Step 5:** Record all numbers, macOS versions and cable model in `docs/measurements.md`. Commit.

**Gate 1:** sender-to-iMac speed over one connection, median of three runs. The result with four connections is shown beside it but doesn't decide. If one connection falls short and four reach 11, or plain sockets are faster, report that as a choice for Tuan. Don't judge the cable below 11 before that comparison. Record the result and the motion target it sets.

| Speed | Decision | Target for full-screen motion |
|---|---|---|
| Below 8 Gbit/s | Stop and report. With Tuan's OK, try MTU 9000 on both ends first, which needs an admin password, then a different cable | None |
| 8 to 11 Gbit/s | Go on, and tell Tuan that 60 fps is not certain | Speed divided by 0.177, less 10% (about 41 fps at 8) |
| 11 Gbit/s or more | Go on | 55 fps or more |

One reduced-color 5K frame is 0.177 Gbit, so 60 of them need 10.6 Gbit/s before any overhead.

---

## Milestone 2: is it better than DisplayBridge?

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
- Create: `CableCore/Sources/CableCore/DisplaySize.swift`, `Sender/VirtualDisplayAPI.h`, `Sender/Sender-Bridging-Header.h`, `Sender/VirtualDisplay.swift`, `Sender/ScreenCapture.swift`
- Modify: `Sender/main.swift`

**Interfaces:**
- Produces: `struct DisplaySize: Equatable, Codable { let width, height: Int }` in points, `enum DisplaySizes { static let standard: DisplaySize; static let all: [DisplaySize]; static let smallerLargest: DisplaySize }`, `final class VirtualDisplay { init?(name: String, serial: UInt32); var displayID: CGDirectDisplayID { get }; var offered: [DisplaySize] { get }; func select(_ size: DisplaySize) -> Bool }`, `struct CapturedFrame { let surface: IOSurface; let dirty: [PixelRect]; let captureNanos: UInt64 }`, `final class ScreenCapture { init(displayID: CGDirectDisplayID); var onFrame: ((CapturedFrame) -> Void)?; var onStop: ((Error) -> Void)?; func start() async throws; func stop() async }`

- [ ] **Step 1:** Reuse OpenDisplay's `Mac/CGVirtualDisplayPrivate.h` as `Sender/VirtualDisplayAPI.h`, and read its `Mac/VirtualDisplay.swift` for the known traps, such as macOS falling back to 1x or mirroring the new display. Don't reuse its loop that puts the size back every 2 seconds. Print the runtime's properties for `CGVirtualDisplayDescriptor` and note in `docs/measurements.md` whether it has color primaries and white point.
- [ ] **Step 2:** Implement `VirtualDisplay`: `hiDPI = 1`, name "iMac", size 597 x 336 mm (the real panel, since macOS seems to pick its default size from it), and vendor `0x3194`, product `0x0500`. The serial comes from the iMac's key, so that macOS keeps the arrangement and size per iMac. If primaries exist, set Display P3.
  - `DisplaySizes.all` is 1600 x 900, 2048 x 1152, 2560 x 1440 (`standard`), 2880 x 1620 and 3200 x 1800. List all five as modes at 60 Hz, the largest first, with `maxPixelsWide` 6400 and `maxPixelsHigh` 3600. macOS refuses the whole list if one is larger than that.
  - `offered` holds the sizes that macOS lists as usable for the desktop with twice as many pixels (`CGDisplayCopyAllDisplayModes` with `kCGDisplayShowDuplicateLowResolutionModes`). If 3200 x 1800 isn't there, or the test script showed that this Mac refuses it, create the display again with `smallerLargest`, 3008 x 1692, in its place and 6016 x 3384 as the maximum.
  - `select` sets the 2x mode with `CGCompleteDisplayConfiguration(.permanently)`, so that macOS saves the same size as the app. After creation, select `standard`, because macOS may start in 1x.
- [ ] **Step 3:** Implement `ScreenCapture`: `width 5120`, `height 2880`, `pixelFormat kCVPixelFormatType_32BGRA`, `colorSpaceName CGColorSpace.displayP3`, `minimumFrameInterval 1/60`, `queueDepth 5`, `showsCursor true`. Skip frames whose status is not `.complete`.
- [ ] **Step 4:** Add a `--capture-test` flag to `main.swift`. It opens a borderless window with a red 100 x 100 point square at a known place on the virtual display, moves it 10 times, and prints each frame's dirty rectangles in pixels.
- [ ] **Step 5:** Run it and allow Screen Recording. Expected: "Displays" settings shows a screen named iMac at 2560 x 1440, and the printed rectangles cover the square's old and new place in pixels. If macOS reports points, multiply by 2 in `ScreenCapture`; downstream code receives pixels only.
- [ ] **Step 6:** The test script passed on the MacBook, with four sizes in the row instead of five. Pick each size for the app's own display, in the row or in the list of all resolutions, and record which ones appear where. Expected: 2560 x 1440 and 2048 x 1152 stay when picked, and the picture is still captured, since capture stays at 5120 x 2880 until Task 14 and macOS scales to that.
  - If another size is missing or refused, record it and go on.
  - If 2048 x 1152 can't be chosen, go on with 2560 x 1440 and report it to Tuan before Task 14.
- [ ] **Step 7:** Select another size and back, then release the `VirtualDisplay`. Expected: the screen disappears within 2 seconds while the app keeps running. One developer reports that it stays until the process ends. If that happens here, move the virtual display into a small helper process that the sender can end, and record it.
- [ ] **Step 8:** Commit: `git commit -am "Add virtual display and screen capture"`

### Task 6: Bare picture on the iMac and gate 2

**Files:**
- Create: `CableCore/Sources/CableCore/FramePacer.swift`, `Sender/StreamSender.swift`, `Receiver/StreamReceiver.swift`, `Receiver/PictureView.swift`, `scripts/deploy-receiver.sh`
- Modify: `Sender/main.swift`, `Receiver/main.swift`
- Test: `CableCore/Tests/CableCoreTests/FramePacerTests.swift`

**Interfaces:**
- Consumes: everything from Tasks 2, 4 and 5
- Produces: `struct FramePacer { init(maxInFlight: Int); mutating func offer(dirty: IndexSet) -> IndexSet?; mutating func acknowledged() -> IndexSet?; mutating func reset(all: IndexSet) }`, `final class PictureView: NSView { func apply(_ packet: FramePacket) throws; func checksum() -> String; var onPresented: ((UInt32) -> Void)? }`

`offer` returns the tiles to send now, or `nil` when `maxInFlight` frames are unconfirmed. The sender uses 3: with 2 the iMac showed 24 fps in full-screen motion, with 3 about 33, and 4 only added delay. Held-back tiles are merged, and `acknowledged()` returns them once there is room. The caller always reads pixels from the newest captured frame, so no old frames queue up.

- [ ] **Step 1: Write the failing tests**

```swift
func testThirdFrameWaitsAndMerges() {
    var p = FramePacer(maxInFlight: 2)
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
- [ ] **Step 3:** Implement `PictureView`: one `bgra8Unorm` texture of 5120 x 2880, a `CAMetalLayer` with `colorspace = displayP3` and `drawableSize` 5120 x 2880. Decode tiles in parallel, upload each with `replace(region:)`, draw 1:1 with nearest sampling, and call `onPresented` from the drawable's presented handler. Reject a packet as a whole before touching the texture, so no half-frame shows. Never write into a texture that the GPU is still drawing: wait until the last draw has finished, or alternate between textures and bring each one up to date. `--verify` can't see such tearing. Use managed storage on the Intel iMac, whose GPU has its own memory.
- [ ] **Step 4:** Implement `StreamReceiver`: listen on the direct cable, no approval yet, borderless full-screen window. Send `ack` with the frame number once the frame is presented. Control-Option-Command-D closes the window. From Task 9 on it also sends `hideDisplay`.
- [ ] **Step 5:** Implement `StreamSender`: one keyframe, then the dirty tiles only. Encode tiles in parallel with `DispatchQueue.concurrentPerform`. Log once a second: fps, Mbit/s, and capture-to-ack delay.
- [ ] **Step 6:** Add `--whole-frames` (send every tile each frame) and `--verify` (once a second the sender sends a SHA-256 of the picture as it stands after that frame; the receiver compares its texture and logs `match` or `MISMATCH`).
- [ ] **Step 7:** Write `scripts/deploy-receiver.sh`: build Release and copy to `$IMAC_HOST:~/Applications/` with `scp`. Run both apps. Expected: the virtual desktop shows on the iMac, and `--verify` prints only `match` for 60 seconds of normal use.
- [ ] **Step 8:** Check that 2560 x 1440 is native. The receiver logs `1:1` only when the packet, the drawable and the window's size in the iMac's real pixels are all 5120 x 2880, and `SCALED` with the three sizes otherwise. Then show a pattern of single-pixel black and white lines on the virtual display, with `--pattern` on the sender. Expected: `1:1`, and an even pattern on the iMac without bands or blur, seen by Tuan.
- [ ] **Step 9 (gate 2, Tuan runs the `sudo` commands):** with the same Mac, power source and screen brightness each time (a MacBook on its charger with the lid open), run the same three-minute script (`scripts/gpu-test.py`) with DisplayBridge at 5120 x 2880, then with this app at its default size, with and without `--whole-frames`: one minute idle, one minute scrolling a long web page full screen, one minute of full-screen video. During each: `sudo powermetrics --samplers gpu_power -i 1000 -n 180`. Record GPU active residency, GPU power and Activity Monitor's CPU use in `docs/measurements.md`. Commit.

**Gate 2:** while idle and while scrolling, the sending Mac's average GPU power and its average GPU active residency are each at least a quarter lower than DisplayBridge's, the app Tuan uses today, in the color mode Tuan uses. Both count, because the GPU changes its clock speed, so the same residency can mean different work. If only one of them passes, show both and let Tuan decide. If neither does, stop and report; the cost is then in drawing the second 5K desktop, and polish won't fix it. The quarter is a proposal for Tuan to adjust.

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
  - `struct ColorPolicy { mutating func frameArrived(linkBusy: Bool, fitsFullColor: Bool, at time: TimeInterval) -> PixelFormat; mutating func sentReduced(_ tiles: IndexSet); mutating func tilesToRepair(at time: TimeInterval) -> IndexSet? }`
  - On `ScreenCapture`: `func setFormat(_ format: PixelFormat) async throws`. On `CapturedFrame`: `let format: PixelFormat`

**No processor converts color.** ScreenCaptureKit delivers NV12 itself during motion, and the iMac's GPU turns it back into RGB. Converting 5K60 tile by tile on the CPU is what this task avoids.

Rules: switch to `.nv12` after 5 busy frames in a row. Return to `.bgr24` after 0.15 seconds without a frame that was busy or wouldn't have fitted in full color. At that point `tilesToRepair` returns every tile last sent in reduced color, once. Waiting only for busy frames to end isn't enough: on a fast cable reduced color fits, so the app would switch back and forth several times a second while a video plays.

An NV12 tile is its Y rows followed by its CbCr rows. Tiles start on multiples of 64, so chroma always lines up.

- [ ] **Step 1: Write the failing tests**

```swift
func testFourBusyFramesStayFullColor()
func testFifthBusyFrameSwitchesToReduced()
func testRepairAfterQuietPeriod() {
    var p = ColorPolicy()
    for i in 0..<5 { _ = p.frameArrived(linkBusy: true, fitsFullColor: false, at: Double(i) / 60) }
    p.sentReduced([4, 5])
    XCTAssertNil(p.tilesToRepair(at: 0.10))
    XCTAssertEqual(p.tilesToRepair(at: 0.25), [4, 5])
    XCTAssertNil(p.tilesToRepair(at: 0.30))
    XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: true, at: 0.31), .bgr24)
}
func testMotionThatOnlyFitsReducedStaysReduced() {
    var p = ColorPolicy()
    for i in 0..<5 { _ = p.frameArrived(linkBusy: true, fitsFullColor: false, at: Double(i) / 60) }
    p.sentReduced([4])
    for i in 5..<300 {
        XCTAssertEqual(p.frameArrived(linkBusy: false, fitsFullColor: false, at: Double(i) / 60), .nv12)
        XCTAssertNil(p.tilesToRepair(at: Double(i) / 60))
    }
}
func testSmallChangesReturnToFullColor()  // after the switch, frames with fitsFullColor true: .bgr24 once 0.15 s have passed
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
- [ ] **Step 6:** Sender: a frame is `linkBusy` when `FramePacer.offer` holds it back. It is `fitsFullColor` when its changed tiles, at 12,288 bytes each and 60 frames a second, need at most 80% of the link's speed. That speed is the bytes acknowledged per second during the busy frames before the switch, kept until the next switch. Follow `ColorPolicy` with `setFormat`. Run a timer every 50 ms for `tilesToRepair`, since a still screen delivers no new frames; when it returns tiles, switch to `.bgr24` and send them from the first full-color frame.
- [ ] **Step 7:** Check full-screen motion with a 5K, 60 fps test clip that changes every pixel, for 60 seconds. Expected: the log shows one switch to `nv12` and none back, the frame rate meets the target from Gate 1, and the delay stays under 30 ms without growing. Record the CPU and GPU use of both Macs.
- [ ] **Step 8:** Pause the clip. Expected: `bgr24` within half a second, and `--verify` prints `match` on the paused picture.
- [ ] **Step 9:** Check scrolling a full-screen page. Expected: 55 fps or more and delay under 30 ms. Record both.
- [ ] **Step 10:** Add the NV12 tile layout to `docs/PROTOCOL.md`. Commit: `git commit -am "Skip unchanged tiles and send reduced color in motion"`

Known from Task 6: in full color, uploading a whole picture takes the iMac 14 to 20 ms, which alone holds motion near 33 fps. If uploading is still the slow stage in NV12, decode into shared Metal buffers and let the GPU copy the tiles into the textures.

If Step 7 misses its target, find the slow stage before changing anything: log the time for capture, compression, sending, decoding and drawing. For NV12 frames, try skipping LZ4 first, since video rarely compresses.

---

## Milestone 4: daily use

### Task 8: Discovery and approval

Carry out Task U1 of the UI plan with this task.

**Files:**
- Create: `CableCore/Sources/CableCore/Identity.swift`, `Handshake.swift` (same folder), `Sender/ReceiverBrowser.swift`, `Receiver/ApprovalWindow.swift`
- Modify: `Sender/StreamSender.swift`, `Receiver/StreamReceiver.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/HandshakeTests.swift`

**Interfaces:**
- Produces: `struct Identity { let name: String; let publicKey: Data; func sign(_ data: Data) throws -> Data; static func loadOrCreate(name: String) throws -> Identity }`, `struct TrustedPeers { func contains(_ publicKey: Data) -> Bool; mutating func add(_ publicKey: Data, name: String); mutating func remove(_ publicKey: Data) }`, `struct SessionKeys { let send: SymmetricKey; let receive: SymmetricKey }`, `struct ReceiverHandshake { var sessionKeys: SessionKeys? { get }; mutating func receive(_ m: Message, trusted: TrustedPeers, isBusy: Bool) throws -> [Action]; mutating func answer(allowed: Bool) -> [Action] }`, and `struct SenderHandshake { var sessionKeys: SessionKeys? { get }; mutating func begin(mayAsk: Bool) -> [Action]; mutating func receive(_ m: Message, trusted: TrustedPeers) throws -> [Action] }`, where `enum Action: Equatable { case send(Message), askUser(name: String), start, refuse(Reason) }` and `enum Reason: String { case busy, declined, badSignature, version, unknown }`

Keys are Ed25519 (`Curve25519.Signing`), kept in the Keychain. Messages are JSON with sorted keys:

1. `hello` from the sender: `version` 1, `name`, `key`, 32-byte `nonce`, `exchange`, a fresh `Curve25519.KeyAgreement` public key, and `mayAsk`, a boolean that is true only after a click on the Mac. A missing `mayAsk` counts as false.
2. `welcome` from the receiver: the same fields without `mayAsk`, plus `width` and `height`.
3. `proof` from each side: a signature over `"lendlight-1" + role + sender nonce + receiver nonce + sender key + receiver key + sender exchange + receiver exchange`.
4. `decision` from the receiver: `allowed`, `waiting`, or a refusal reason.

`begin` gives the `hello` to send. The receiver checks the proof first. Then a known key starts, an unknown key with `mayAsk` gives `askUser`, and an unknown key without it gives `refuse(.unknown)` and no window. The sender then removes that iMac from its approved ones. After `askUser`, the receiver answers `waiting`, and `answer` takes the click in `ApprovalWindow`: **Allow** gives the `allowed` decision and `start`, **Don't Allow** gives `refuse(.declined)`. Without an open question, `answer` gives nothing.

`sessionKeys` is `nil` until `start`. It comes from HKDF-SHA256 over the shared secret, with both nonces as salt, sender's first, and `"lendlight-1 to receiver"` or `"lendlight-1 to sender"` as info. Only Task 12 uses it. It is here so that the handshake doesn't change after Macs have been paired.

- [ ] **Step 1: Write the failing tests**

```swift
func testKnownPeerStartsWithoutAsking()
func testUnknownPeerAsksThenStartsOnAllow()
func testUnknownPeerIsRefusedOnDecline()
func testSameNameWithNewKeyAsksAgain()        // trusted key A named "MacBook Pro", hello with key B, same name
func testReplayedProofIsRefused()             // valid proof from an earlier nonce: .refuse(.badSignature)
func testSecondSenderGetsBusy()               // isBusy true: .refuse(.busy), no askUser
func testNewerVersionIsRefused()              // version 2: .refuse(.version)
func testChangedExchangeKeyIsRefused()        // proof over another exchange key: .refuse(.badSignature)
func testBothSidesGetMatchingKeys()           // sender.send == receiver.receive and the reverse, send != receive, nil before start
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter HandshakeTests`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Receiver: advertise `_lendlight._tcp` with one `NWListener` per direct cable (`requiredInterface` from `DirectCable.networkInterface(for:)`). TXT record: `v=1`, `id` = first 16 hex digits of the SHA-256 of the key, `state` = `ready` or `busy`. Rebuild the listeners when `NWPathMonitor` reports a change. Report when local network access was refused (U1 step 5). Keep the decoder limit at 4 KiB until `start`.
- [ ] **Step 4:** Sender: `ReceiverBrowser` publishes `[FoundReceiver]`, where `struct FoundReceiver: Identifiable { let id: String; let name: String; let state: String; let endpoint: NWEndpoint; let interface: NWInterface }`, keeping only results seen on a direct cable. It also reports when local network access was refused (U1 step 5). Connect with `requiredInterface` set to that interface.
- [ ] **Step 5:** Replaced by Task U1: `ApprovalWindow` as in the UI design. It wakes the iMac's screen when it asks, and closes when the connection ends.
- [ ] **Step 6:** Check on both Macs. Expected: the iMac is found within 2 seconds of plugging in the cable; it asks once, after a click on the Mac, and never again; and with the cable out and both on the same Wi-Fi, nothing is found.
- [ ] **Step 7:** Add the handshake to `docs/PROTOCOL.md`. Commit: `git commit -am "Add discovery and approval"`

### Task 9: Auto-connect and the menu bar app

Carry out Task U2 of the UI plan with steps 1 to 3, then U3. U4 replaces step 4, and U5 the menu in step 5.

**Files:**
- Create: `CableCore/Sources/CableCore/ConnectionPolicy.swift`, `Sender/SenderApp.swift`, `Receiver/ReceiverApp.swift`, `Receiver/dev.lendlight.receiver.agent.plist`
- Modify: `project.yml`, `Sender/StreamSender.swift`, `Receiver/StreamReceiver.swift`, both `main.swift` files
- Test: `CableCore/Tests/CableCoreTests/ConnectionPolicyTests.swift`

**Interfaces:**
- Produces: `struct ConnectionPolicy { enum Event { case found(id: String, trusted: Bool), lost, connected, failed, userConnect(id: String), userDisconnect, woke, otherScreens(present: Bool), cancel, refused(Reason), mayCapture(Bool), captureFailed }; enum Mode { case display, input, idle }; enum Command: Equatable { case connect(id: String), disconnect, retry(after: TimeInterval), removeDisplay(after: TimeInterval), keepDisplay, use(Mode), forget(id: String), none }; var isPaused: Bool; mutating func handle(_ event: Event) -> [Command] }`

Rules: retry after 0.5, 1, 2, then every 5 seconds. A lost connection removes the virtual display after 10 seconds when another screen is present, and keeps it when none is, because a mini would otherwise be left with no screen at all. `userDisconnect` while connected gives `disconnect` and removes the virtual display at once. With no other screen, it keeps the display and gives `use(.idle)` instead, so the connection stays, and a paused Mac still connects, in `idle`. After `refused` with `declined`, `version`, `badSignature` or `unknown`, nothing is retried until `userConnect`. After `busy`, the Mac connects once the iMac is announced as `ready`. Until Screen Recording is allowed, the mode is `idle` and no virtual display is created. U2 has these rules in full, and the `mode` messages `display`, `idle`, `showDisplay` and `hideDisplay`. `isPaused` means that you disconnected the display. It is saved, so it survives sleep and a restart of the app.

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
func testDisconnectClosesTheConnection()  // .otherScreens(present: true), connected, .userDisconnect: [.disconnect, .removeDisplay(after: 0)]
func testRetryDelays()                    // 0.5, 1, 2, 5, 5 and back to 0.5 after .connected
func testLostConnectionRemovesDisplayAfterTenSeconds()   // .otherScreens(present: true), .lost gives .removeDisplay(after: 10)
func testLostConnectionKeepsDisplayWhenItIsTheOnlyOne()  // .otherScreens(present: false), .lost gives .keepDisplay
func testUnpluggingTheOtherScreenCancelsRemoval()        // .lost, then .otherScreens(present: false) gives .keepDisplay
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter ConnectionPolicyTests`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Both sides send `heartbeat` every second and drop the connection after 3 seconds of silence. On every new connection, reset the decoder and call `FramePacer.reset(all:)`, so the first frame is a keyframe.
- [ ] **Step 4:** Replaced by Task U4: a small menu and a main window. **Open at login** is `SMAppService.mainApp`.
- [ ] **Step 5:** The menu, the main window and the bar over the picture are Task U5. **Disconnect display** is on the bar, not in the menu. On the iMac, **Open at login** is a login agent (`SMAppService.agent`) with `KeepAlive` set to `SuccessfulExit: false`, so launchd also opens the app again after a crash. Its property list is `dev.lendlight.receiver.agent.plist`, with `Label` and `BundleProgram` pointing to the app's own executable, and `project.yml` copies it into the app at `Contents/Library/LaunchAgents`. A second copy exits at once with code 0. launchd may watch only a copy that it started itself, so U5 step 6 checks whether the app is reopened after a crash in the session in which **Open at login** was turned on.
- [ ] **Step 6:** Check: pull and replug the cable 20 times. Expected: each reconnect takes under 5 seconds, no crash, windows stay in place when the cable returns within 10 seconds, windows move to another screen when it doesn't and one is present, and the iMac shows its own desktop while unplugged.
- [ ] **Step 7:** Commit: `git commit -am "Add auto-connect and menu bar apps"`

### Task 10: Lock screen, sleep and wake

**Files:**
- Create: `Sender/PowerState.swift`, `Receiver/ScreenPower.swift`
- Modify: `Sender/StreamSender.swift`, `Sender/ScreenCapture.swift`, `Receiver/StreamReceiver.swift`

**Interfaces:**
- Produces: `status` message payload, JSON: `{"screen": "active" | "locked" | "asleep" | "noPicture"}`. `noPicture` means that Screen Recording is missing or the capture failed. The iMac then shows its own desktop and a note (U5 step 7)

- [ ] **Step 1:** Sender: watch `com.apple.screenIsLocked` and `com.apple.screenIsUnlocked` (`DistributedNotificationCenter`), and `screensDidSleep` and `screensDidWake` (`NSWorkspace`). Send `status` on each change.
- [ ] **Step 2:** Sender: while locked, connected and on mains power, hold `kIOPMAssertionTypePreventUserIdleDisplaySleep` for 10 minutes (`UserDefaults` key `lockedDisplayMinutes`), then release it. Release it at once when the charger is unplugged (`IOPSNotificationCreateRunLoopSource`), so battery use follows macOS's own sleep times. A Mac without a battery always counts as on mains power. In one published test, capture stopped about a minute after locking without this.
- [ ] **Step 3:** Sender: when capture stops because the display slept, keep the connection and the virtual display. Restart capture on `screensDidWake` and send a keyframe.
- [ ] **Step 4:** Receiver: hold the display awake while `active` or `locked`. On `asleep`, release that and run `/usr/bin/pmset displaysleepnow`. On `active` or `locked` after sleep, call `IOPMAssertionDeclareUserActivity` to wake the screen.
- [ ] **Step 5:** Receiver: hold `kIOPMAssertionTypePreventUserIdleSystemSleep` while a direct cable is present, so the iMac can still answer when only its screen is off.
- [ ] **Step 6:** Check each and record the result in `docs/measurements.md`:
  - Lock with Control-Command-Q: the lock screen shows on the iMac, the password dots appear while typing, and unlocking returns the desktop.
  - Leave it locked with `lockedDisplayMinutes` set to 2: both screens go dark, and a key on the sending Mac brings the lock screen back.
  - Put the Mac to sleep and wake it, 20 times: connected again in under 5 seconds each time.
  - MacBook: close the lid for a minute, then open it: connected again in under 5 seconds.
  - MacBook: unplug the charger while locked: the display assertion is gone from `pmset -g assertions`.
  - MacBook: closed lid, on the charger, with an external keyboard and mouse: record whether the iMac picture stays for 10 minutes. This is a finding, not a pass or fail. If the MacBook sleeps, write "lid open only" in the README and add no workaround.
- [ ] **Step 7:** Commit: `git commit -am "Handle lock screen, sleep and wake"`

**Gate 3:** Tuan uses the app as the normal screen at 2560 x 1440, for as long as needed. Brightness is still set on the iMac itself. Collect what needs fixing, fix it, and check the fixes with Tuan. Go on only when Tuan says so.

---

## Milestone 5: display sizes

### Task 14: Sizes picked in System Settings

This task comes right after Gate 3 and needs nothing from Tasks 11 to 13. Get 2048 x 1152 working first, then the other scaled sizes. None of them may make 2560 x 1440 slower or less sharp.

**Files:**
- Create: `CableCore/Sources/CableCore/DisplaySizePolicy.swift`, `StreamSize.swift` (same folder), `Sender/DisplaySizeWatcher.swift`
- Modify: `Sender/VirtualDisplay.swift`, `Sender/ScreenCapture.swift`, `Sender/StreamSender.swift`, `Sender/TileComparer.swift`, `Receiver/PictureView.swift`, `Receiver/Picture.metal`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/DisplaySizePolicyTests.swift`, `StreamSizeTests.swift`

**Interfaces:**
- Consumes: `DisplaySize`, `DisplaySizes`, `VirtualDisplay.offered` and `select`, `PixelRect`, `TileGrid`, `FramePacket`, `FramePacer`, `width` and `height` of the iMac's panel from `welcome`
- Produces:
  - `struct PixelSize: Equatable { let width, height: Int }`
  - `struct ShownSize: Equatable { let points: PixelSize; let pixels: PixelSize; var isRetina: Bool { get } }`
  - `struct DisplaySizePolicy { enum Event { case disturbed, shows(ShownSize) }; enum Command: Equatable { case select(DisplaySize), capture(ShownSize), save(DisplaySize) }; init(saved: DisplaySize?, offered: [DisplaySize]); mutating func handle(_ event: Event, at time: TimeInterval) -> [Command] }`
  - `enum StreamSize { static func toSend(drawn: PixelSize, panel: PixelSize) -> PixelSize; static func place(_ picture: PixelSize, on panel: PixelSize) -> PixelRect }`
  - On `PixelRect`: `func grown(by pixels: Int, within size: PixelSize) -> PixelRect`
  - On `ScreenCapture`: `func setSize(drawn: PixelSize, sent: PixelSize) async throws`

The packet needs no change: it already carries width and height.

| Size in points | Drawn | Sent | Full color, whole frame | Reduced color at 60 fps |
|---|---|---|---|---|
| 1600 x 900 | 3200 x 1800 | 3200 x 1800 | 138 Mbit | 4.1 Gbit/s |
| 2048 x 1152 | 4096 x 2304 | 4096 x 2304 | 226 Mbit | 6.8 Gbit/s |
| 2560 x 1440 | 5120 x 2880 | 5120 x 2880 | 354 Mbit | 10.6 Gbit/s |
| 2880 x 1620 | 5760 x 3240 | 5120 x 2880 | 354 Mbit | 10.6 Gbit/s |
| 3200 x 1800 | 6400 x 3600 | 5120 x 2880 | 354 Mbit | 10.6 Gbit/s |

Rules of `DisplaySizePolicy`. macOS doesn't say who changed a size, so the time decides:

- The wanted size is the saved one, or `standard`. If it isn't offered on this Mac, it is the offered size with the nearest width.
- `disturbed` means that the display was created, the Mac woke, or another screen came, went or changed its mirroring. A size change alone is not a disturbance.
- In the 5 seconds after `disturbed`, any size but the wanted one gives `select`, at most 5 times. After that, the policy gives in and gives `capture` for what is shown, without `save`.
- Later, a change is Tuan's own pick. It gives `capture`, and also `save` when it is one of the offered sizes in Retina. Other sizes are followed but not saved, so the saved size returns after the next disturbance.
- The same size again gives nothing.

`toSend` returns the drawn size when it fits the panel. Otherwise it shrinks it to fit, keeping the shape, rounded to even numbers. `place` centers the picture on the panel as large as it fits.

- [x] **Step 1: Write the failing tests**

```swift
func testDefaultIsChosenWhenMacOSStartsIn1x() {
    var p = DisplaySizePolicy(saved: nil, offered: DisplaySizes.all)
    XCTAssertEqual(p.handle(.disturbed, at: 0), [])
    XCTAssertEqual(p.handle(.shows(plain(5120, 2880)), at: 0.2), [.select(DisplaySizes.standard)])
    XCTAssertEqual(p.handle(.shows(retina(2560, 1440)), at: 0.4), [.capture(retina(2560, 1440))])
}
func testPickInSystemSettingsStaysAndIsSaved() {
    var p = settledAtDefault()
    XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 10),
                   [.capture(retina(3200, 1800)), .save(DisplaySize(width: 3200, height: 1800))])
    XCTAssertEqual(p.handle(.shows(retina(3200, 1800)), at: 11), [])
}
func testPickReturnsAfterWaking()               // pick 3200 x 1800, .disturbed at 20, default shown at 21: [.select(3200 x 1800)]
func testOtherSizesAreFollowedButNotSaved()     // 800 x 600 at 40: [.capture] only; .disturbed at 50, shown at 51: [.select(saved)]
func testGivesInAfterFiveTries()                // saved 1600 x 900, 1x shown six times in 3 seconds: five .select, then [.capture]; again at 9: []
func testMissingSizeBecomesTheNearest()         // saved 3200 x 1800, offered up to 3008 x 1692: selects 3008 x 1692
func testStreamSizes() {
    let panel = PixelSize(width: 5120, height: 2880)
    XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 3200, height: 1800), panel: panel), .init(width: 3200, height: 1800))
    XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 5760, height: 3240), panel: panel), panel)
    XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 6400, height: 3600), panel: panel), panel)
    XCTAssertEqual(StreamSize.toSend(drawn: .init(width: 6016, height: 3384), panel: panel), panel)
    XCTAssertEqual(StreamSize.place(.init(width: 1600, height: 1200), on: panel), .init(x: 640, y: 0, width: 3840, height: 2880))
}
func testGrownRectStaysInside()                 // (0, 10, 5, 5) grown by 2 within 100 x 100: (0, 8, 7, 9)
func testGridForLargerText()                    // 3200 x 1800: 50 x 29 tiles, and the last row is 8 pixels high
```

`retina(w, h)` is a `ShownSize` with twice as many pixels as points, `plain` one with the same number, and `settledAtDefault()` the policy after the first test.

- [x] **Step 2:** Run `swift test --package-path CableCore --filter "DisplaySizePolicyTests|StreamSizeTests"`, expected to fail to compile. Implement, then run again, expected to pass.
- [x] **Step 3:** `DisplaySizeWatcher`: on `CGDisplayRegisterReconfigurationCallback`, and once a second during the 5 seconds after a disturbance, read `CGDisplayCopyDisplayMode` of the virtual display and pass it to the policy. Pass `disturbed` when the display is created, on `screensDidWake`, and when the set of screens or their mirroring changes. Carry out `select` with `VirtualDisplay.select`, and keep `save` in `UserDefaults` under the iMac's public key.
- [x] **Step 4:** On `capture`, `ScreenCapture.setSize` updates the running stream with `updateConfiguration`. It drops every frame until one arrives with the new size, and treats that one as changed everywhere, because WebRTC's authors found that the change list is wrong right after a new configuration. `StreamSender` then makes a new `TileGrid` and `TileComparer`, calls `FramePacer.reset(all:)` and sends a keyframe. If no frame comes within half a second, as on a still screen, restart the stream.
- [x] **Step 5:** While macOS shrinks the picture, map the changed areas to the sent size and grow each by 2 pixels, because shrinking spreads a change to its neighbors. Extend `--capture-test` to all five sizes and print the raw rectangles next to `contentRect` and `contentScale`, since it isn't clear which size they refer to.
- [x] **Step 6:** Receiver: a keyframe with a new size gets new textures and a new format map, and the old picture stays on screen until that keyframe is complete. Refuse a packet that is larger than the panel, or that has a new size without being a keyframe. Draw 1:1 with nearest sampling when picture and panel are equal, and with a bicubic shader otherwise. `drawableSize` stays the panel's size. Fill what `place` leaves free with black.
- [x] **Step 6b (Tuan compares):** In the first test on December 28, Tuan found 2048 x 1152 a bit blurry in Lendlight, but sharp as the iMac's own setting. At that point macOS still enlarged the picture on the MacBook. Build two ways behind a hidden flag, show Tuan the same small text in both and next to the iMac's own desktop, and keep the better one:
  - **Shader:** the bicubic drawing from step 6.
  - **The iMac's own scaling:** while the picture shows, set the iMac's screen to the same size in points with a `CGDisplayConfigRef` completed as `kCGConfigureForAppOnly`, so macOS undoes it when the app ends, also after a crash. Draw the 4096 x 2304 pixels 1:1. This should take the same path as the iMac's own setting. Put the iMac's size back when the picture hides or the connection ends. Check that windows on the iMac's desktop are where they were.
  - **Decided on December 28, 2026:** By eye, Tuan found 2048 x 1152 with the bicubic shader about 98 percent as sharp as the iMac's own setting. So the shader stays, and the second way is removed. The second way was not compared by eye.
- [ ] **Step 7:** Check each on the real Macs and record it in `docs/measurements.md`:
  - System Settings on the sending Mac shows the sizes for iMac. Write down whether as a row or a list, and which one it calls Default. Pick each one ten times, in any order. Expected: the new picture is complete within 1 second, with no black screen and no reconnect. Lendlight never changes the pick back.
  - The MacBook's own size and the windows on it don't change. Windows on the iMac may move, as with any monitor.
  - Pick More Space, then disconnect and reconnect, pull the cable for 15 seconds, sleep and wake, and restart the Mac. Expected: More Space is back each time, within 5 seconds of the picture.
  - Pick a 4:3 size from the list of all resolutions. Expected: black bars left and right, and nothing is stretched.
  - `--verify` prints only `match` at every size, also in the minute after a change.
  - Put a page of small text side by side: Lendlight at a size, and a photo of the iMac's own desktop at the same size. Expected: about as sharp. If the two larger sizes look worse, note it for open question 19.
  - At every size, repeat the scrolling and motion checks of Task 7 and the GPU measurement of gate 2. 2048 x 1152 must meet the targets, and 1600 x 900 too if it stays. For the two larger ones, record frame rate and GPU use next to DisplayBridge's from gate 2.
  - On the mini with no other screen, change the size from the iMac itself.
- [ ] **Step 8 (Tuan decides):** Tuan tests each scaled size on the iMac with normal work and says which ones stay. Take the others out of `DisplaySizes.all`, and out of the tests that name them, and record the decision. Remove none before that.
- [ ] **Step 9:** Run Task 6 step 8 again at 2560 x 1440. Expected: still `1:1` and an even pattern.
- [x] **Step 10:** Describe in `docs/PROTOCOL.md` when a picture may change size. Commit: `git commit -am "Follow sizes picked in System Settings"`

---

## Milestone 6: brightness

### Task 11: Brightness

Carry out Task U6 of the UI plan with steps 7, 9 and 10. It replaces the menu parts, and the setup window becomes a sheet.

**Files:**
- Create: `CableCore/Sources/CableCore/BrightnessDefaults.swift`, `BrightnessMessage.swift`, `BrightnessPolicy.swift`, `BrightnessKeyRouter.swift` (same folder), `Shared/PanelBrightness.swift`, `Sender/BrightnessSource.swift`, `Sender/BrightnessKeys.swift`, `Sender/BrightnessSetupSheet.swift`, `Receiver/BrightnessControl.swift`, `Receiver/BrightnessIndicator.swift`
- Modify: `project.yml`, `Sender/StreamSender.swift`, `Sender/SenderApp.swift`, `Receiver/StreamReceiver.swift`, `Receiver/ReceiverApp.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/BrightnessMessageTests.swift`, `BrightnessPolicyTests.swift`, `BrightnessKeyRouterTests.swift`

**Interfaces:**
- Consumes: `Message`, `WireError`, `VirtualDisplay.displayID`, the `status` message from Task 10
- Produces:
  - `enum BrightnessMessage: Equatable { enum Automatic: String { case on, off, unknown }; enum Following: String { case none, following, failed, paused }; case source(level: Double, byKey: Bool), noSource, step(count: Int, fine: Bool), showSettings, hideSettings, state(automatic: Automatic, following: Following); func encoded() -> Data; init(decoding: Data) throws }`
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
| `{"kind":"hideSettings"}` | Both | You clicked **Show the picture again** on the Mac, or **Back to {name}** on the iMac |
| `{"automatic":"off","following":"following","kind":"state"}` | iMac | Once after connecting, and when either value changes. `automatic` is `on`, `off`, or `unknown` when it can't be read. `following` is `none`, `following`, `failed` when automatic brightness couldn't be switched off, or `paused` when it was turned on by hand |

A level outside 0 to 1, a `count` other than 1 or -1, or an unknown `kind`, `automatic` or `following` is `WireError.malformed`.

**Changed on December 29, 2026: unified brightness.** Tuan wants one brightness on both screens instead of an iMac that follows. The switch is now called **Unify brightness**, and **Follow Again** is **Unify Again**. This replaces what the rules and tests below say about `offset`:

- There is no `offset` any more. Target = the MacBook's level, kept between 1/16 and 1.
- `step` while following moves the iMac's target as before. The sender moves the MacBook by the same step with `BrightnessPolicy.stepped(by:isFine:from:)`, and its next `source` says so.
- `changedOnIMac` while following gives `tell(level)`. The iMac sends `{"kind":"changed","level":0.75}`, and the sender sets the MacBook to it.
- The sender sets the MacBook's level only while the iMac's `following` is `following`, and never its automatic setting.

The setting is on the sender, which simply sends no levels while it is off. What the iMac does with them is decided on the iMac, in `BrightnessPolicy`, so a Linux sender can use the same messages. Rules:

- A `source` starts following. If the iMac's automatic brightness is off already, `save` and an ease to the target come at once.
- If it is on, `save` notes the iMac's level and automatic setting, then `setAutomatic(false)` switches it off. The ease comes only after `automatic(isOn: false)` confirms it.
- `switchFailed` gives `forget` and `askUser`, and `following` becomes `failed`. If you then turn it off by hand, `automatic(isOn: false)` starts following.
- `automatic(isOn: true)` while following means you turned it on yourself. It gives `forget`, and `following` becomes `paused`. The app does not switch it off again until a `noSource` and a new `source` arrive.
- A `source` that arrives while switching, `failed` or `paused` is remembered and gives no command. `unknown` counts as off, because nothing could be put back.
- Target = the MacBook's level + `offset`, kept between 1/16 and 1, with an ease of 1 second.
- `source` with `byKey` true while already following eases to the new target over 0.1 seconds instead of 1, and `offset` stays. (Changed on December 29, 2026. Before, the iMac stayed as it was.)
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
func testKeyOnTheMacBookMovesTheIMacToo() {
    var p = BrightnessPolicy(automaticIsOn: false)
    _ = p.handle(.source(level: 0.5, byKey: false))
    XCTAssertEqual(p.handle(.source(level: 0.75, byKey: true)), [.ease(to: 0.75, over: 0.1)])
    XCTAssertEqual(p.handle(.source(level: 0.5, byKey: false)), [.ease(to: 0.5, over: 1)])
}
func testNeverBelowOneStep()                      // source 0: ease to 0.0625
func testChangeOnTheIMacBecomesTheOffset()        // source 0.5, changedOnIMac 0.75, source 0.25: ease to 0.5
func testClosedLidKeepsTheLevel()                 // automatic off from the start: source, noSource: []
func testOpenedLidFollowsAgain()                  // source 0.5, noSource, source 0.25: [.ease(to: 0.25, over: 1)], no second save
func testDisconnectRestoresOnce()                 // source, disconnected: [.restore]; disconnected again: []
func testLevelChosenAfterFollowingStays()         // source, noSource, step: [.forget, .ease, .show]; disconnected: []
func testMessagesRoundTrip()                      // all six kinds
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
- [ ] **Step 4 (needs both Macs, do this before the rest):** `scripts/imac-auto-brightness-test.sh` already passed on the iMac on December 28. Add a `--brightness-test` flag to each app.
  - Sender: for 60 seconds, print the time, the level and whether a message or a once-a-second check found the change. Also print each brightness key event with its type and code. Write the event tap of Step 6 now for this, and allow Accessibility. Cover the MacBook's light sensor, beside its camera, for 10 seconds, then press both keys on the built-in keyboard and on any external one.
  - Receiver: through `BrightnessControl` (Step 8), written now: print the level and whether automatic brightness is on, once a second. Ease to one step above and one step below the present level, then back. Run it twice, with the iMac's automatic brightness on and off.
  - Expected: covering the sensor gives changing levels, and the iMac moves without visible steps both times. The printed automatic state follows the switch in System Settings. With automatic on, wait 5 minutes and check that macOS still adapts normally.
  - Record all of it in `docs/measurements.md`. If the sensor changes nothing, leave following out and keep the keys. If the switch works but System Settings doesn't show it, or automatic brightness doesn't adapt again afterwards, treat it as a `FAIL`. If the iMac's level can't be set, stop and report. Don't work around either.
- [ ] **Step 5:** `BrightnessSource`, active only while following is on: watch the built-in screen with `PanelBrightness.observe`, plus a check once a second in case a message is missed. Send at most 20 levels a second, always the newest. Mark a change `byKey` during the second after `passFromMacBook`. Send `noSource` when the built-in screen leaves the active display list or `AppleClamshellState` on `IOPMrootDomain` becomes true. Hold back a level below 0.02 for one second first, because a closing lid can report 0 before macOS says it is closed. Send nothing while `status` is `asleep`, and the current state after waking.
- [ ] **Step 6:** `BrightnessKeys`: a `CGEvent` tap at `.cgSessionEventTap`, `.headInsertEventTap`, `.defaultTap`, for system-defined events only (type 14, subtype 8, key codes `NX_KEYTYPE_BRIGHTNESS_UP` and `NX_KEYTYPE_BRIGHTNESS_DOWN`). Add `keyDown` and `keyUp` for codes 144 and 145 only if Step 4 showed that a keyboard sends those, because that means seeing every key typed. The pointer is on the iMac when `NSEvent.mouseLocation` is inside the `NSScreen` of `VirtualDisplay.displayID`. Task 12 adds a second case, controlling the iMac with the display off. Return `nil` from the tap for `step` and `swallow`, and do the sending outside the callback. Turn the tap on again after `.tapDisabledByTimeout`.
- [ ] **Step 7:** The tap needs the Accessibility permission. Ask once, after the first connection, with `AXIsProcessTrustedWithOptions`. While it is missing, show it in the Accessibility row of the main window (U6 step 3), whose button opens that settings page. Keep the tap only while connected, and check `AXIsProcessTrusted()` every second: remove the tap as soon as it is false. A report to Apple describes the keyboard and mouse freezing when the permission is taken from an app whose tap is still on.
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
- [ ] **Step 9:** The setting and its instructions. The UI design has the texts:
  - Sender's main window: **Follow the MacBook's brightness**, a switch that starts from `BrightnessDefaults.followMacBook`. On a Mac without a built-in screen it is greyed out. The line under it depends on the newest `state`, as `FollowSituation` in U6 says. **Show How…** opens the sheet below. **Follow Again** sends `noSource`, then `source`.
  - `BrightnessSetupSheet` is the fallback, a sheet on the main window (U6 step 4). It opens by itself only right after the switch was turned on, when `following` becomes `failed` or `automatic` is `unknown`. It closes by itself when `automatic` becomes `off`.
  - Turning the setting off sends `noSource`. If the iMac's automatic brightness was turned off by hand through the sheet, the line under the switch says that it can be turned on again, until the window closes.
  - Receiver, on `showSettings`: hide the picture window, open the Displays page of System Settings, and float a small **Back to {name}** button. The picture returns on that button, on `hideSettings`, or when automatic brightness goes off.
  - `StreamReceiver` passes `disconnected` to the policy at once after `goodbye` or a **Disconnect display** click, and 10 seconds after a lost connection unless the same sender comes back. If another sender connects within those 10 seconds, pass `disconnected` first.
- [ ] **Step 10:** `BrightnessIndicator`: a sun symbol and 16 segments, low in the middle of the iMac's screen, for one second after `show`. Draw it in its own layer above the picture, so that `--verify` still prints `match`.
- [ ] **Step 11:** Check each and record the result in `docs/measurements.md`:
  - New installation, nothing changed in settings: the iMac keeps adapting by itself, its automatic setting is never touched, and no `source` is sent. Check this with the mini too.
  - Following off, pointer on the iMac, both keys, pressed and held: the iMac moves within 0.2 seconds and shows the indicator, and the MacBook's level does not change. Repeat with the iMac's automatic brightness on and off, and on the mini with an external keyboard.
  - Turn following on with the iMac's automatic brightness on: it goes off by itself, System Settings on the iMac shows that, and the iMac eases to the MacBook's level. Turn following off: it is on again, and the iMac adapts to the room.
  - Fallback, with a debug flag that makes `setAutomatic` fail: turn the switch on, and the sheet opens and the iMac doesn't follow. The button brings up the iMac's Displays page. Turn the switch off there: the picture returns and following starts, without another click.
  - While following, turn the iMac's automatic brightness on by hand: following pauses within 2 seconds, the window and menu say why, and the iMac's setting stays on. Click **Follow Again**: following starts again.
  - Following: shine a light on the MacBook's sensor, then cover it. The iMac follows within 2 seconds, with no jump or flicker.
  - Following: put both screens side by side at 25%, 50%, 75% and 100% with a white window. Record whether they look alike.
  - Following, pointer on the MacBook, both keys: both screens change, and the iMac within 0.2 seconds.
  - Following: set the iMac two steps brighter, cover the sensor, then disconnect and reconnect. The difference is still there.
  - Following: note the iMac's level and automatic setting before connecting, once with the setting on and once off. Both are back after **Disconnect display**, after pulling the cable for 15 seconds, after quitting the iMac app, and within 15 seconds of `kill -9` on it.
  - Following: close the MacBook's lid. The iMac does not go dark, and its automatic brightness is on again if it was on before.
  - Turn the Accessibility permission off while connected, with a remote login open in case input stops. Keyboard and mouse still work, and the iMac still follows.
  - Lock the Mac and press the keys. This is a finding, not a pass or fail.
- [ ] **Step 12:** Add the six messages to `docs/PROTOCOL.md`. Commit: `git commit -am "Add brightness keys and optional following"`

---

## Milestone 7: keyboard and trackpad

### Task 12: Share the keyboard and trackpad

Carry out Task U7 of the UI plan with steps 6 to 8. It replaces the menu parts and the panel's layout.

**Files:**
- Create: `CableCore/Sources/CableCore/InputDefaults.swift`, `InputEvent.swift`, `SealedInput.swift`, `EdgeCrossing.swift`, `InputRouter.swift`, `HeldInput.swift`, `RemotePointer.swift`, `KeyMap.swift`, `FeelReport.swift` (same folder), `Sender/InputCapture.swift`, `Sender/ControlPanel.swift`, `Receiver/InputPlayer.swift`
- Modify: `CableCore/Sources/CableCore/ConnectionPolicy.swift`, `Identity.swift` (same folder), `Sender/StreamSender.swift`, `Sender/SenderApp.swift`, `Sender/BrightnessKeys.swift`, `Receiver/StreamReceiver.swift`, `Receiver/ReceiverApp.swift`, `Receiver/ApprovalWindow.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/InputEventTests.swift`, `SealedInputTests.swift`, `EdgeCrossingTests.swift`, `InputRouterTests.swift`, `HeldInputTests.swift`, `RemotePointerTests.swift`, `KeyMapTests.swift`, `FeelReportTests.swift`; extend `ConnectionPolicyTests.swift` and `HandshakeTests.swift`

**Interfaces:**
- Consumes: `Message`, `WireError`, `ConnectionPolicy`, `TrustedPeers`, both handshakes and their `SessionKeys`, `BrightnessKeyRouter`, the `step` message from Task 11
- Produces:
  - `enum InputDefaults { static let share = true; static let push: Double = 20; static let aliveEvery: TimeInterval = 0.1; static let silence: TimeInterval = 0.4 }`
  - `enum GesturePhase: UInt8 { case none, mayBegin, began, changed, ended, cancelled }`
  - `struct ScrollStep: Equatable { var lineX, lineY: Int32; var pointX, pointY, fixedX, fixedY: Double; var isContinuous: Bool; var phase, momentum: GesturePhase }`
  - `enum ScreenEdge: UInt8 { case left, right, top, bottom; var opposite: ScreenEdge { get } }`
  - `enum InputEvent: Equatable { case enter(edge: ScreenEdge, position: Double), move(dx: Double, dy: Double), button(number: UInt8, isDown: Bool, clickCount: UInt8), scroll(ScrollStep), key(usage: UInt32, isDown: Bool, isRepeat: Bool), releaseAll, alive, played(sequence: UInt32), pushedBack(position: Double), stopped }`
  - `struct InputPacket: Equatable { let sequence: UInt32; let nanos: UInt64; let event: InputEvent; func encoded() -> Data; init(decoding: Data) throws }`
  - `struct SealedInput { init(sendKey: SymmetricKey, receiveKey: SymmetricKey); mutating func seal(_ packet: InputPacket) throws -> Data; mutating func open(_ data: Data) throws -> InputPacket }`
  - `struct EdgeCrossing { init(edge: ScreenEdge, screen: CGRect, span: ClosedRange<Double>); mutating func moved(dx: Double, dy: Double, at location: CGPoint, buttonHeld: Bool) -> Double? }`
  - `struct InputRouter { enum Captured: Equatable { case move, button(UInt8, isDown: Bool), key(UInt32, isDown: Bool), scroll(phase: GesturePhase, momentum: GesturePhase), switchShortcut }; enum Decision: Equatable { case toMac, toIMac, swallow, end }; var isControlling: Bool { get }; mutating func begin(held: Set<UInt32>, buttons: Set<UInt8>); mutating func handle(_ event: Captured) -> Decision; mutating func lost() }`
  - `struct HeldInput { mutating func note(_ event: InputEvent); mutating func releaseAll() -> [InputEvent] }`
  - `struct RemotePointer { init(screens: [CGRect]); mutating func move(dx: Double, dy: Double, actual: CGPoint) -> CGPoint }`
  - `enum KeyMap { static func usage(forKeyCode: UInt16) -> UInt32?; static func keyCode(forUsage: UInt32) -> UInt16? }`
  - `struct FeelReport { init(sent: [InputPacket], played: [InputPacket], playedAt: [UInt64]); var missing: Int; var outOfOrder: Int; var distanceError: Double; var unevenness99: TimeInterval }`
  - On `TrustedPeers`: `func mayControl(_ publicKey: Data) -> Bool?; mutating func setMayControl(_ allowed: Bool, _ publicKey: Data)`. `nil` means never asked.
  - On `ConnectionPolicy`: `init(sharesInput: Bool = false)`, `Event.sharing(isOn: Bool)`. `Mode` and `Command.use(Mode)` are there since Task 9

**Connection.** The cable carries either the picture or the input, never both. `ConnectionPolicy` keeps the Task 9 rules while sharing is off. With sharing on:

- `userDisconnect` while connected gives `use(.input)` and removes the virtual display at once, or `keepDisplay` with no other screen. The connection stays.
- While `isPaused`, a trusted iMac is still connected to, and `connected` gives `use(.input)`. It never gives `use(.display)`.
- `userConnect` gives `use(.display)`.
- `sharing(isOn: false)` while paused gives `disconnect`, as in Task 9, or `use(.idle)` with no other screen.

Message type `mode` carries JSON with sorted keys, only after `start`. `display`, `idle`, `showDisplay` and `hideDisplay` are there since Task 9 (`ModeMessage`). This task adds `input` and `state`:

| Message | From | Meaning |
|---|---|---|
| `{"kind":"display"}`, `{"kind":"input"}`, `{"kind":"idle"}` | Mac | What the connection is used for now. Before `input`, the sender stops capture and drops frames it hasn't sent |
| `{"input":"ready","kind":"state"}` | iMac | Answer to `input`, sent once the picture is hidden: `ready`, `asking`, `refused`, `stopped` (from the iMac's menu) or `noPermission`. The sender takes no input until `ready` |
| `{"kind":"showDisplay"}` | iMac | You chose **Show {name}'s screen** in the iMac's menu |
| `{"kind":"hideDisplay"}` | iMac | You disconnected the display on the iMac. The Mac handles it like `userDisconnect` |

**Input on the wire.** Message type `input` holds one sealed `InputPacket`: event kind `UInt8`, sequence `UInt32`, sender's time in nanoseconds `UInt64`, then the fields in the order above, little-endian. Keys are USB usage codes, page in the upper 16 bits, so a Linux sender can use the same messages. A packet is at most 256 bytes. An unknown kind, a value that isn't finite or leftover bytes is `WireError.malformed`, and `input` before `ready` closes the connection.

**Encryption.** The two keys, one per direction, are the `SessionKeys` from Task 8. `SealedInput` uses `ChaChaPoly` with a counter as nonce, and refuses a counter that isn't the next one.

**Rules for switching:**

- `EdgeCrossing` returns the place along the edge, 0 to 1, once the pointer has pushed `InputDefaults.push` points further outward while at the edge. Moving away starts the count again. It never crosses with a button held.
- The edge is the one where the virtual display last touched another screen, with the shared part as `span`. It is saved when the display is removed. Without one, it is the right edge of the main screen. The iMac uses the opposite edge for coming back, and reports `pushedBack`.
- Control-Option-Command-K switches either way. While controlling, the router answers `end` before it looks at anything else, and never sends it. On the way over, the app gets it from `RegisterEventHotKey`, so that Lendlight sees no typing while you use the MacBook.
- `begin` gets the keys and buttons that are down at that moment, read with `CGEventSource.keyState` and `buttonState`.
- A key or button is released on the Mac where it was pressed. If it was held while switching to the iMac, its release goes `toMac`. If it was held while switching back, the iMac gets `releaseAll` and the later release is `swallow`.
- Scroll steps belong to the Mac where the scroll began, momentum included. Steps left over after switching back are `swallow`, and the iMac gets one last step with `cancelled`.
- `lost()` ends control, and everything still held on the iMac is `swallow` when released.

**Rules on the iMac:**

- `RemotePointer` adds each movement to the pointer's actual place. It keeps the fraction of a point that macOS drops, unless the iMac's own mouse moved the pointer by more than 1 point. It stays within the iMac's screens.
- `HeldInput` lists what is down. `releaseAll`, `enter`, `goodbye`, `stopped`, a closed connection, or `InputDefaults.silence` without any packet releases everything, the last pressed first.
- When the iMac app starts, it releases every key and button that macOS still reports as down. A crash of the app would otherwise leave them pressed.
- Both sides send `alive` every `aliveEvery` seconds while controlling. If the sender hears nothing for `silence`, it calls `lost()`.

- [ ] **Step 1: Write the failing tests**

```swift
func testSharingDefault() { XCTAssertTrue(InputDefaults.share) }
func testEventsRoundTrip()                        // every kind, with fractions: move(dx: 0.25, dy: -1.5)
func testBadPacketsThrow()                        // unknown kind, NaN movement, phase 9, one byte too many, one too few
func testSealedPacketOpensOnce()                  // open(seal(x)) == x; opening the same data again throws
func testChangedOrSkippedPacketIsRefused()        // one bit flipped; packet 3 before packet 2
func testWrongDirectionKeyIsRefused()
func testNoCrossingWithoutAPush() {
    var c = EdgeCrossing(edge: .right, screen: CGRect(x: 0, y: 0, width: 1440, height: 900), span: 0...900)
    XCTAssertNil(c.moved(dx: 12, dy: 0, at: CGPoint(x: 1439, y: 450), buttonHeld: false))
    XCTAssertEqual(c.moved(dx: 12, dy: 0, at: CGPoint(x: 1439, y: 450), buttonHeld: false)!, 0.5, accuracy: 0.001)
}
func testMovingAwayStartsThePushAgain()           // 12 right, 5 left, 12 right: nil every time
func testNoCrossingOutsideTheSharedPartOrWithAButton()
func testHeldCommandIsReleasedWhereItWasPressed() {
    var r = InputRouter()
    r.begin(held: [0x0700E3], buttons: [])
    XCTAssertEqual(r.handle(.key(0x0700E3, isDown: false)), .toMac)
    XCTAssertEqual(r.handle(.key(0x070004, isDown: true)), .toIMac)
}
func testKeyHeldWhileSwitchingBackIsSwallowed()   // A down on the iMac, switchShortcut: .end; A up: .swallow; A down: .toMac
func testLostConnectionGivesTheKeyboardBack()     // A down on the iMac, lost(): A up .swallow, B down .toMac, isControlling false
func testMomentumDoesNotFollowBack()              // scroll on the iMac, end, momentum steps: .swallow; new began: .toMac
func testMacBookMomentumDoesNotCross()            // begin, then momentum steps without a began: .toMac; new began: .toIMac
func testReleaseAllReleasesOnceLastFirst()        // Shift, A, button 0 down: button, A, Shift up; again: []
func testSlowMovementAddsUp()                     // ten moves of 0.1 from x 100, actual rounded down each time: x is 101
func testOwnMouseTakesOver()                      // actual jumps by 300 points: the next move starts there
func testPointerStaysOnTheScreens()               // two screens of different height: never in the gap
func testKeyMapGoesBothWays()                     // every key code in the table; kVK_ANSI_A (0) is 0x070004
func testFeelReportFindsWhatIsMissing()           // one move left out, two swapped: missing 1, outOfOrder 1
func testFeelReportNeedsNoSharedClock()           // played clock 5 s ahead, same spacing: unevenness99 is 0
func testDisconnectDisplaySwitchesToInput() {
    var p = ConnectionPolicy(sharesInput: true)
    _ = p.handle(.otherScreens(present: true))
    _ = p.handle(.found(id: "a", trusted: true)); XCTAssertTrue(p.handle(.connected).contains(.use(.display)))
    XCTAssertEqual(p.handle(.userDisconnect), [.removeDisplay(after: 0), .use(.input)])
    _ = p.handle(.lost)
    XCTAssertTrue(p.handle(.found(id: "a", trusted: true)).contains(.connect(id: "a")))
    XCTAssertEqual(p.handle(.connected), [.use(.input)])
    XCTAssertTrue(p.handle(.userConnect(id: "a")).contains(.use(.display)))
}
func testMiniWithoutAScreenKeepsItsDisplay()      // .otherScreens(present: false), .userDisconnect: [.keepDisplay, .use(.input)]
func testDisplayApprovalDoesNotAllowInput()       // add(key): contains is true, mayControl is nil
```

- [ ] **Step 2:** Run `swift test --package-path CableCore`, expected to fail to compile. Implement, then run again. Expected: all pass, the Task 8 and 9 tests included.
- [ ] **Step 3 (needs both Macs, do this before the rest):** write `InputCapture` and `InputPlayer` as in steps 4 and 5, with an `--input-test` flag on each app that logs only movements and scroll steps. Record in `docs/measurements.md`:
  - **Fine movement:** move one finger as slowly as you can for 10 seconds. Compare three readings: the delta fields read as `Double`, the change in `event.location` with the pointer not frozen, and the undocumented fields 170 and 171. Use the first one that has fractions of a point and adds up to the distance the pointer travels on the MacBook by itself. If none does, stop and report, because whole points would make precise pointing coarser than on the MacBook.
  - **Rate:** how many movements and scroll steps a second macOS gives during steady strokes. In one report, a Magic Trackpad sent about 65 a second and macOS filled in the rest.
  - **No second acceleration:** the same strokes, slow and fast. Expected: `FeelReport.distanceError` is below 1 point in total. If the iMac moves further, it accelerates posted events, so set the pointer's place only, and check again.
  - **Scrolling:** 20 flicks, on Safari, Finder and a long list. Expected: `missing` and `outOfOrder` are 0, the page runs out and bounces at the end as on the MacBook, and the direction is right with "Natural scrolling" set differently on the two Macs.
  - **Delay and evenness:** 2,000 movements while the iMac is idle, then while it plays a video. Expected: `played` comes back in under 3 ms at the median and under 8 ms for 99%, and `unevenness99` is under 2 ms.
  - If delay or evenness fails, find the slow stage first: log the time in the tap, before sending, after receiving and after posting. Don't hide unevenness with a delay buffer.
- [ ] **Step 4:** `InputCapture`: an active `CGEvent` tap at `.cghidEventTap`, `.headInsertEventTap`, `.defaultTap`, on its own thread with `.userInteractive` priority. That place comes before typing apps such as EVKey or OpenKey, which would otherwise change the keys first. It runs only in input mode.
  - Before switching, only a `.listenOnly` tap for movement runs, for `EdgeCrossing`. The active tap for everything else starts with `begin` and stops with `end`.
  - While controlling it returns `nil` for `toIMac` and `swallow`. Brightness keys pass through to `BrightnessKeys`, whose router then gets `pointerOnIMac: true`. Volume and media keys go out as consumer usages. Caps Lock is sent as its on or off state.
  - On switching over: hide the pointer with `CGDisplayHideCursor`, after setting the private connection property `SetsCursorInBackground`, and freeze it with `CGAssociateMouseAndMouseCursorPosition(false)`. On the way back, undo both and put the pointer at the edge.
  - End control when the Mac locks or its screen sleeps.
  - Send each event at once in its own message, with `noDelay` on. Never merge or wait. Hold a `ProcessInfo` activity with `.latencyCritical` while controlling, on both Macs.
  - On `.tapDisabledByTimeout`: end control and leave the tap off until the next switch by hand. Check `AXIsProcessTrusted()` every second, as in Task 11 step 7, and remove the tap as soon as it is false.
- [ ] **Step 5:** `InputPlayer` posts at `.cghidEventTap`, on its own `.userInteractive` thread, from one `CGEventSource` with `localEventsSuppressionInterval` 0.
  - Movements: a `mouseMoved` or dragged event at the place from `RemotePointer`, with the delta fields filled in. Posted places aren't accelerated again; step 3 checks that.
  - Clicks carry the click count from the sender, so double clicks follow the MacBook's speed. Scroll steps carry all fields of `ScrollStep`, both phases included.
  - Keys: set the modifier flags from the keys held on the iMac by this sender. Pass repeats on as they come, because macOS doesn't repeat posted keys by itself.
  - On `enter`, and every 30 seconds of use, call `IOPMAssertionDeclareUserActivity`, which also wakes the screen. The sender does the same, so that it doesn't lock while you work on the iMac. Answer each packet with `played`.
- [ ] **Step 6:** Secure input: on switching over, and every half second while controlling, check `IsSecureEventInputEnabled()`. If it is on, activate the sender and make `ControlPanel` key, which takes the focus from the password field. If it is still on after half a second, the panel says "A password field on this Mac is holding the keyboard. The trackpad works, but typing doesn't reach the iMac." Keys that macOS withholds can't be caught.
- [ ] **Step 7:** Permission and approval:
  - The first `input` from a sender whose `mayControl` is `nil` gives `asking` and this window on the iMac: "Let “{name}” control this iMac with its keyboard and trackpad? It will be able to type and click in every app here." Buttons **Allow** and **Don't Allow**. The choice is saved with the key. **Don't Allow** is not asked again until you turn on **Allow it to control this iMac** in the iMac's window.
  - The iMac needs Accessibility to post events. Ask after **Allow**, with `AXIsProcessTrustedWithOptions`. Until it is given, answer `noPermission`, and the sender's window and menu say so, as in the UI design.
  - On the sender, the permission from Task 11 step 7 covers this too. From macOS 27.3 it is under System & App Protection Override, and one developer found that the narrower **Choose Apps** isn't enough. If `AXIsProcessTrustedWithOptions` shows no prompt, open that settings page and show the steps in a window.
- [ ] **Step 8:** Windows, menus and panel, as in U7:
  - Sender: **Share keyboard and trackpad** is a switch in the main window that starts from `InputDefaults.share`, with a line under it. The menu gets **Control iMac** while the display is off and the iMac is `ready`.
  - `ControlPanel`: a small floating window on the MacBook, "Controlling {iMac}. Control-Option-Command-K brings you back.", shown while controlling.
  - Receiver: **Show {name}'s screen** is in the menu since Task 9, and **Stop {name} controlling this iMac** joins it while a sender is in control. **Allow it to control this iMac** is a switch in the window. The menu bar icon changes while a sender is in control.
  - In input mode the iMac follows its own sleep settings: release the display assertion from Task 10 step 4, and ignore the sender's `asleep`.
  - In input mode the sender sends no brightness levels. The iMac passes `disconnected` to `BrightnessPolicy` when `mode` leaves `display`, and shows `BrightnessIndicator` in a small window of its own.
  - With no other screen on the sender, control starts at once after `ready`. There, the shortcut connects the display again instead of giving the input back to a Mac without a screen.
- [ ] **Step 9:** Check each and record the result in `docs/measurements.md`:
  - **Disconnect display**, then push through the edge: the pointer comes out on the iMac at the same height, and back again. 50 crossings, none by accident during 10 minutes of normal work.
  - Side by side: the same ten movements on both Macs, as listed here: slow circle, fast flick across the screen, stop on a 10-point button, drag a window, select text, double-click a word, long scroll, flick and catch, swipe back a page in Safari, bounce at the end of a list. Tuan says for each whether it feels the same.
  - Film the finger and both screens at 240 frames a second for three quick starts. Expected: the iMac's pointer starts no more than one of its refreshes, 17 ms, after the MacBook's own does in the same test.
  - During a steady stroke, count refreshes without a new pointer place on each Mac with a display link. Expected: the iMac has no more than the MacBook's screen set to 60 Hz, within 1 percentage point.
  - The same ten movements with Universal Control instead, and with an external display on the MacBook if there is one. This is a comparison, not a pass or fail.
  - Pull the cable while holding Command and A, 20 times: nothing stays pressed on either Mac, and the MacBook has its keyboard back within half a second. The same with `kill -9` and `kill -STOP` on the iMac app, where a held key may stay down until launchd opens the app again. Expected: within 15 seconds.
  - `kill -9` and `kill -STOP` on the sender while controlling, with a remote login open: the MacBook's keyboard, trackpad and pointer work again. Record how long it takes.
  - Command-Tab, Command-Space, Mission Control, Control-arrows, Option-Command-Escape, volume, play, Caps Lock and Globe: record which Mac reacts. Only the iMac should.
  - Type Vietnamese with macOS's own Telex on the iMac, then with EVKey or OpenKey if Tuan uses one, running on neither, one and both Macs.
  - Type in a password field on the iMac, on its lock screen, and with a password field active on the MacBook.
  - The iMac's own mouse and keyboard, used while controlling and during a drag.
  - Brightness keys while controlling, with following on and off before the disconnect: only the iMac changes.
  - Mac mini, with and without a monitor. MacBook on battery and in Low Power Mode.
  - The iMac denies control: no input arrives, and the sender's window says so. A display-only approval gives no input.
- [ ] **Step 10:** Add `mode`, `input`, the encryption and the approval to `docs/PROTOCOL.md`. Commit: `git commit -am "Share the keyboard and trackpad while the display is off"`

**Pass condition:** the trackpad targets in the design's "How we'll know it works" table. Until they pass on the MacBook, sharing stays off in the released app and the README doesn't promise it.

### Task 13: Pinch and swipes between spaces

**Files:**
- Create: `CableCore/Sources/CableCore/GesturePhases.swift`, `Shared/GestureEvent.swift`
- Modify: `CableCore/Sources/CableCore/InputEvent.swift`, `InputDefaults.swift` (same folder), `Sender/InputCapture.swift`, `Receiver/InputPlayer.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/GesturePhasesTests.swift`; extend `InputEventTests.swift`

**Interfaces:**
- Consumes: everything from Task 12
- Produces:
  - `enum GestureKind: UInt8 { case magnify, rotate, smartMagnify, swipeSideways, swipeUpDown, spread }`
  - `struct GestureStep: Equatable { let kind: GestureKind; let phase: GesturePhase; let amount, velocityX, velocityY: Double }`, and `InputEvent.gesture(GestureStep)`
  - `struct GesturePhases { mutating func accept(_ step: GestureStep) -> [GestureStep]; mutating func cancelOpen() -> [GestureStep] }`
  - `enum GestureEvent { static func read(_ event: CGEvent) -> GestureStep?; static func make(_ step: GestureStep) -> [CGEvent]? }`
  - `static let gestures: Set<GestureKind>` in `InputDefaults`, holding only the kinds that passed Step 3

macOS has no public way to make these events. Other apps post private ones: event types 29 and 30, with the kind in field 110, progress in 124, velocity in 129 and 130, and the phase in 132. From macOS 27 the content sits in an attached event instead, and macOS 26 turned the sideways direction around. The iMac stays on macOS 15 or earlier, so only reading has to know the newer forms. `amount` is always positive for right, up, zoom in and spread apart.

`GesturePhases` runs on the iMac. It drops a step without a `began`, and closes an open gesture with `cancelled` when a new one starts, on `releaseAll` and on lost input. A swipe left halfway would otherwise keep the desktop between two spaces.

- [ ] **Step 1: Write the failing tests**

```swift
func testCompletePinchPassesUnchanged()           // began, changed, changed, ended
func testStepWithoutABeginningIsDropped()
func testNewGestureCancelsTheOpenOne()            // sideways began, magnify began: sideways cancelled, then magnify began
func testLostInputCancelsOnce()                   // began, cancelOpen: [cancelled]; cancelOpen again: []
func testGestureRoundTrip()                       // every kind and phase; an amount that isn't finite throws
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "GesturePhasesTests|InputEventTests"`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3 (needs both Macs, do this before the rest):** implement `GestureEvent` and add gestures to `--input-test`. GlassPad (MIT) shows how to post a pinch and a swipe, and iss which fields each macOS version uses; iss states no licence, so don't copy from it. For each kind, record:
  - whether the tap sees it on the MacBook, and whether returning `nil` keeps the MacBook from reacting
  - whether the iMac follows the fingers, stops and reverses with them, and settles like its own
  - pinch in Safari, Preview, Photos and Maps; rotate in Preview; double-tap to zoom in Safari
  - swipes between spaces and full-screen apps, Mission Control, App Exposé, show desktop and the apps view
  - Notification Center from the right edge, and three-finger look-up. No known method; record only what happens
- [ ] **Step 4:** Put a kind into `InputDefaults.gestures` only if it follows the fingers and never gets stuck in 50 tries. A kind that isn't in the set is not sent. For a swipe between spaces, Mission Control or App Exposé that failed, send the matching shortcut once at `ended` instead: Control with Left, Right, Up or Down. If the MacBook still reacts to a kind, leave that kind to the MacBook and say so in the README.
- [ ] **Step 5:** Check: pull the cable and press the shortcut in the middle of a pinch and of a swipe, 20 times each. Expected: the iMac's desktop settles on one space, and the next gesture works.
- [ ] **Step 6:** Replace "planned" in the design's gesture table with the result for each kind. Add the gesture packet to `docs/PROTOCOL.md`. Commit: `git commit -am "Share pinch and swipes between spaces"`

---

## Milestone 8: final checks

### Task 15: Final checks

**Files:**
- Create: `scripts/check-brightness.sh`, `scripts/check-input.sh`, `Shared/Assets.xcassets`
- Modify: `project.yml`, `README.md`, `docs/measurements.md`

- [ ] **Step 1:** `check-brightness.sh` fails if, in `Sender`, `Receiver`, `Shared` or `CableCore/Sources`, any of these is found: `DisplayServices` outside `Shared/PanelBrightness.swift`; `PanelBrightness.setLevel` or `PanelBrightness.setAutomatic` outside `Receiver/BrightnessControl.swift`; `IODisplaySetFloatParameter` or `CoreDisplay_Display_SetUserBrightness` anywhere. Run it. Expected: exit code 0.
- [ ] **Step 2:** `check-input.sh` fails if, in the same folders, any of these is found: `CGEvent.tapCreate` outside `Sender/InputCapture.swift` and `Sender/BrightnessKeys.swift`; `.post(tap:` outside `Receiver/InputPlayer.swift`; a `print`, `NSLog`, `os_log` or `Logger` call in `InputEvent.swift`, `KeyMap.swift`, `InputCapture.swift` or `InputPlayer.swift`, apart from lines marked `// input-test only`. Run it. Expected: exit code 0.
- [ ] **Step 3:** Brightness check, with the iMac's slider at about 40% first. Connect, disconnect and reconnect five times with following off. Expected: the slider never moves by itself, apart from macOS's own automatic changes. Repeat with following on, once with the iMac's automatic brightness on before connecting and once off. Expected: the iMac only eases to the MacBook's level plus your adjustment, never to 100% on the way, and has its earlier level and automatic setting back after each disconnect.
- [ ] **Step 4:** Color check: show the same Display P3 test image on the iMac's own desktop and through the app, and compare with Digital Color Meter in "Display native values". Expected: each channel within 1. If the virtual display has no P3 setting, record the difference and switch capture to sRGB.
- [ ] **Step 5:** Eight-hour run with `--verify` on. Expected: only `match`, no steady growth in memory in either app, and the same delay at the end as at the start. Then one hour of controlling the iMac with the display off, with the same expectations for memory and input delay.
- [ ] **Step 6:** Repeat the checks of Tasks 6 to 14 on the other Mac, so both the MacBook and the mini are covered. On the mini, also check it with no monitor attached: restart, log in by typing the password unseen, and the desktop appears on the iMac within 15 seconds without a click.
- [ ] **Step 7:** Fill in every target from the spec's "How we'll know it works" table with the measured value and pass or fail, one column per Mac.
- [x] **Step 8:** The app icon for both apps. Tuan supplied it on December 28: the Liquid Glass icon for the Mac app in `Sender/AppIcon.icon`, the flat one for the iMac app in `Receiver/Assets.xcassets`, with its drawings in `design/icon/`.
- [ ] **Step 9:** Complete `README.md`: install, permissions (including Accessibility on the sending Mac for the brightness keys and input sharing, its new name and warnings from macOS 27.3, and Accessibility on the iMac for input sharing only), how brightness behaves on each Mac, how to switch the keyboard and trackpad and get them back, which gestures work, turning off Universal Control, the typing method to set on the iMac, the monthly Screen Recording prompt, where the login screen shows on each Mac, the closed-lid result, the display sizes that stayed with their measured speed and GPU use, extra battery use, and protected video showing black. Remove the Team ID and the iMac's address from `docs/measurements.md` before the repository becomes public; they stay in the git history, so tell Tuan before that happens. Commit.

---

## How to start

The design and this plan were reviewed together on December 28, 2026. Work through one milestone at a time, and start a new session for each, so it begins with a clear head. The superpowers plugin must be installed in Claude Code. Say:

> Use superpowers:subagent-driven-development to carry out docs/superpowers/plans/2026-12-27-lendlight-plan.md, Milestone 1 only. Read the design in docs/superpowers/specs and docs/measurements.md first. Check the open points under "Before you start" that Milestone 1 needs, and tell me if one fails. Work and commit on master, with no other branch, and push nothing. Stop at Gate 1 and show me the numbers.

Repeat for each milestone in the order above, always on `master`. Stop at every gate.

## Open questions

Each is answered by the task that meets it. Question 13 is settled: sharing stays in version 1 in full.

1. **Change list:** does ScreenCaptureKit report tight changed areas on a virtual display, or must every frame be compared?
2. **Switching formats:** how long does the change between full and reduced color take, and does it drop frames? The other choice is two capture streams.
3. **P3 color:** can the virtual display carry the iMac's P3 range? If not, is standard color good enough?
4. **Cursor:** should the pointer be sent separately, so it stays quick when the link is full?
5. **Network:** is one TCP connection enough for 11 Gbit/s, or are several needed? Task 3 measures one and four.
6. **GPU cost:** how much of DisplayBridge's load is encoding, and how much is drawing the desktop? This decides whether Gate 2 can pass.
7. **Frame timing:** the two Macs' screens refresh at slightly different moments. Show frames at once, or hold one back for smoothness?
8. **Releases:** sign and notarize the free download with the paid Apple developer account, or ask users to build it or allow it by hand?
9. **Same slider, same look:** do the MacBook and the iMac look equally bright at the same level? If not, is your own adjustment enough, or should the app translate levels with a small curve?
10. **Taking the slider for the sensor:** macOS doesn't say what changed the MacBook's level, so dragging its slider also moves the iMac. Is that what you want?
11. **Keys with the iMac's automatic brightness on:** does macOS treat a level set by Lendlight like a press of its own keys, and keep adapting from there? Task 11 step 4 looks for this.
12. **Putting automatic brightness back:** after hours of following, should the iMac return to its old level first, as planned, or go straight to what its own sensor suggests?
13. **Universal Control first:** does Apple's own feature already feel smooth enough on these two Macs? If so, is sharing without Wi-Fi, Bluetooth and one Apple Account still worth Tasks 12 and 13?
14. **Whole points or finer:** does macOS give the app the trackpad's movement in fractions of a point? If only in whole points, which of the three readings in Task 12 step 3 keeps slow movement fine?
15. **Pointer distance:** points are about a sixth larger on the iMac, and its desktop is wider. Is 1:1 in points right, as planned, or should there be a speed setting for the iMac?
16. **Gestures on two macOS versions:** the MacBook may run macOS 27 while the iMac stays on 15. Can a swipe read on one be rebuilt for the other?
17. **If a gate fails:** Tasks 12 and 13 don't depend on the cable's speed or the GPU. Should they go ahead on their own?
18. **Which size is called Default:** macOS may mark another size than 2560 x 1440 as Default for a virtual display. Does that matter if everything else works?
19. **Who shrinks the larger sizes:** macOS does it while capturing, as planned. If that looks worse than on a real iMac, should the Mac send the whole drawn picture and let the iMac shrink it? That takes 1.3 to 1.6 times as much of the cable.
20. **More Space on a basic M1:** if 3200 x 1800 isn't possible there, is 3008 x 1692 a good largest size?
