# Lendlight UI Implementation Plan

> **State on December 29, 2026:** all planned code is written. Many boxes below were never ticked, so they don't show what is open. The checks that are still open stand in the table "Targets of the design" in [measurements](../../measurements.md).

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A small menu and one main window on each Mac, plus the approval windows, the brightness setup sheet and indicator, and the control panel, all in plain native macOS.

**Architecture:** This plan extends the [build plan](2026-12-27-lendlight-plan.md) and is carried out inside its Tasks 8, 9, 11 and 12, never on its own. All choices of text, button and state are pure, tested code in `CableCore`. Each app has one observable model that turns its connection into those states. The SwiftUI views only show them.

**Tech Stack:** SwiftUI (`MenuBarExtra`, grouped `Form`), AppKit for windows and panels, ServiceManagement, IOKit, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-28-lendlight-ui-design.md` (“the UI design”). Texts, sizes and states are fixed there. Copy them from it word for word.

## How this fits the build plan

Everything in the build plan stays valid unless this table replaces it.

| UI task | Carry it out | Replaces or adds in the build plan |
|---|---|---|
| U1 | with Task 8 | Replaces step 5. Adds to steps 1 to 4 |
| U2 | with Task 9, steps 1 to 3 | Adds events, commands and messages |
| U3 | after U2 | New |
| U4 | instead of Task 9, step 4 | Replaces it |
| U5 | instead of the menu in Task 9, step 5 | Replaces the menu. The login agent and the second copy's exit stay |
| U6 | with Task 11, steps 7, 9 and 10 | Replaces the menu parts and `BrightnessSetupWindow` |
| U7 | with Task 12, steps 6 to 8 | Replaces the menu parts and the panel's layout |

Task 10 also needs one addition, given in U5 step 7. Before U1, add the changes listed at the end of the UI design to the existing design and plan, so that no later session follows the old text.

## Global Constraints

- All Global Constraints of the build plan apply. No UI before Gate 2 passes, no brightness code or input capture before Gate 3, except pure rules.
- Sender: macOS 14.0 or later. Receiver: macOS 13.0 or later. Apple frameworks only.
- Standard controls, system font, system accent color, light and dark mode. No custom styling, except the brightness indicator.
- Main windows: 460 points wide, as tall as their content, not resizable.
- Texts are sentence case and exactly as in the UI design. English only.
- Status is always in words. A symbol or color only repeats it.
- Names from the other computer are shown only through `PeerName.shown`.
- No window opens by itself, except: the main window at launch while nothing is approved, an approval window, and the brightness sheet right after its switch was turned on.
- Never log names, keys or anything typed.
- Commit steps name their files. Commit on `master`, and never push without asking Tuan.

## Review Focus

1. **The iMac forgot the Mac, and the Mac reconnects by itself:** no question appears on the iMac. The Mac shows "ready" and waits for a click. (U1, U2)
2. **A name with line breaks or 500 characters:** the approval window keeps its layout, and the name can't add text that looks like Lendlight's own. (U1)
3. **A mini with no other screen disconnects the display with sharing off:** the iMac can still bring the picture back. (U2)
4. **The iMac announces "busy" because of this Mac itself:** the Mac doesn't show "in use" for its own connection. (U3)
5. **The display is off, and the connection for sharing drops and returns:** the Mac keeps showing "display off" with **Connect display**, not "reconnecting…". (U3)

## File Structure

```
CableCore/Sources/CableCore/
  PeerName.swift            makes a name safe to show
  ApprovalQuestion.swift    texts of the two questions
  ModeMessage.swift         display, idle, showDisplay, hideDisplay
  IMacLink.swift            what the Mac knows about one iMac, and its status text and button
  MacLink.swift             the same on the iMac, and its notes
  MacProblem.swift          the one problem line in the Mac's menu
  BarReveal.swift           when the iMac's own mouse shows the bar
  FollowSituation.swift     lines under the brightness switch, and when the sheet opens
  SharingSituation.swift    lines under the sharing switch
  IndicatorSegments.swift   how full each of the 16 segments is
Shared/
  MainWindowController.swift  one window, the Dock icon rule, opening it
  LoginItem.swift             Open at login, turned on once
  SettingsPage.swift          opens pages of System Settings
Sender/
  SenderModel.swift           state for the menu and the window
  SenderApp.swift             app, menu
  SenderView.swift            main window
  Permissions.swift           Screen Recording and Accessibility
  BrightnessSetupSheet.swift, ControlPanel.swift
Receiver/
  ReceiverModel.swift, ReceiverApp.swift, ReceiverView.swift
  ApprovalWindow.swift, PictureBar.swift
  SettingsHelpPanel.swift     “Back to {name}”
  BrightnessIndicator.swift
```

Each `CableCore` file has a test file of the same name plus `Tests`.

---

### Task U1: Approval window and who may ask (with Task 8)

**Files:**
- Create: `CableCore/Sources/CableCore/PeerName.swift`, `ApprovalQuestion.swift` (same folder), `Receiver/ApprovalWindow.swift`
- Modify: `CableCore/Sources/CableCore/Handshake.swift`, `Sender/ReceiverBrowser.swift`, `Receiver/StreamReceiver.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/PeerNameTests.swift`, `ApprovalQuestionTests.swift`; extend `HandshakeTests.swift`

**Interfaces:**
- Consumes: Task 8's `ReceiverHandshake`, `SenderHandshake`, `TrustedPeers`
- Produces:
  - `enum PeerName { static func shown(_ raw: String) -> String }`
  - `enum ApprovalQuestion: Equatable { case display(name: String), control(name: String); var title: String { get }; var detail: String { get } }`
  - `SenderHandshake.begin(mayAsk: Bool) -> [Action]` instead of `begin()`, and `Reason.unknown`
  - `@MainActor final class ApprovalWindow: NSPanel { init(_ question: ApprovalQuestion, answered: @escaping (Bool) -> Void); func show(); func withdraw() }`
  - `enum SearchProblem { case localNetworkRefused }`, published by both the browser and the listener

`hello` carries `mayAsk` as a JSON boolean. A missing one counts as false. The iMac checks the proof first, as before. Then a known key starts, an unknown key with `mayAsk` asks, and an unknown key without it gets `refuse(.unknown)`.

- [ ] **Step 1: Write the failing tests**

```swift
func testNameIsMadeSafe() {
    XCTAssertEqual(PeerName.shown("MacBook\nPro\u{202E}"), "MacBook Pro")
    XCTAssertEqual(PeerName.shown(String(repeating: "a", count: 500)).count, 40)
    XCTAssertEqual(PeerName.shown(" \n "), "Unknown Mac")
}
func testQuestions() {
    XCTAssertEqual(ApprovalQuestion.display(name: "MacBook").title, "Let “MacBook” use this iMac as its display?")
    XCTAssertEqual(ApprovalQuestion.display(name: "MacBook").detail, "It then connects by itself when the cable is in.")
    XCTAssertEqual(ApprovalQuestion.control(name: "MacBook").title, "Let “MacBook” control this iMac with its keyboard and trackpad?")
    XCTAssertEqual(ApprovalQuestion.control(name: "MacBook").detail, "It will be able to type and click in every app here.")
}
func testUnknownPeerWithoutAClickIsNotAsked()   // begin(mayAsk: false), key not trusted: [.refuse(.unknown)] and no askUser
func testKnownPeerNeedsNoClick()                // begin(mayAsk: false), key trusted: starts
func testMissingMayAskCountsAsFalse()           // hello JSON without the field, key not trusted: .refuse(.unknown)
```

In Task 8's own tests, use `begin(mayAsk: true)` wherever the iMac is expected to ask.

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "PeerNameTests|ApprovalQuestionTests|HandshakeTests"`, expected to fail to compile. Implement, then run again, expected to pass. `PeerName.shown` turns line breaks into spaces, removes Unicode control and format characters, trims, then cuts to 40 characters. `ApprovalQuestion` applies it itself.
- [ ] **Step 3:** `ApprovalWindow`: a `.nonactivatingPanel` at level `.modalPanel`, `collectionBehavior` `[.canJoinAllSpaces, .fullScreenAuxiliary]`, centered on the built-in screen, app icon on top, buttons **Don't Allow** and **Allow**. No button reacts to Return. Escape is **Don't Allow**. `withdraw` closes it without calling `answered`.
- [ ] **Step 4:** `StreamReceiver`: on `askUser`, call `IOPMAssertionDeclareUserActivity` to wake the screen, then show the window. Call `withdraw` when the connection ends. While a question is open, pass `isBusy: true` for other connections.
- [ ] **Step 5:** `ReceiverBrowser` and the listener report `localNetworkRefused` when their state is `.waiting` with `NWError.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))`, and clear it when they become ready.
- [ ] **Step 6:** Check on both Macs:
  - The window shows above a full-screen app, and Return does nothing.
  - With the iMac's screen asleep, clicking on the Mac wakes it.
  - Pulling the cable closes the question, and the next click asks again.
  - Turn Local Network off for each app in turn. Expected: that app logs `localNetworkRefused`. Record it in `docs/measurements.md`. If macOS doesn't report it on one of them, note that, and the UI there keeps its normal text.
- [ ] **Step 7:** Add `mayAsk` and `unknown` to `docs/PROTOCOL.md`. Commit together with Task 8.

### Task U2: Connection rules the UI needs (with Task 9)

**Files:**
- Create: `CableCore/Sources/CableCore/ModeMessage.swift`
- Modify: `CableCore/Sources/CableCore/ConnectionPolicy.swift`, `Sender/StreamSender.swift`, `Sender/SenderRun.swift`, `Receiver/StreamReceiver.swift`, `Receiver/PictureWindow.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/ModeMessageTests.swift`; extend `ConnectionPolicyTests.swift`

**Interfaces:**
- Consumes: Task 9's `ConnectionPolicy`, `Reason` from U1
- Produces:
  - `enum ModeMessage: Equatable { case display, idle, showDisplay, hideDisplay; func encoded() -> Data; init(decoding: Data) throws }`. Task 12 adds `input` and `state`
  - On `ConnectionPolicy`: `Event.cancel`, `.refused(Reason)`, `.mayCapture(Bool)`, `.captureFailed`; `enum Mode { case display, input, idle }`; `Command.use(Mode)`, `.forget(id: String)`

Rules, on top of Task 9's:

- `connected` gives `use(.display)`, or `use(.idle)` while capture isn't allowed. `mayCapture(true)` while connected and not paused gives `use(.display)`. Capture counts as allowed until the app says otherwise.
- `userDisconnect` with no other screen gives `[.keepDisplay, .use(.idle)]`. While paused with no other screen, a trusted iMac is still connected to, and `connected` gives `use(.idle)`. With another screen, Task 9's rules stay.
- `userConnect` while already connected gives `use(.display)` and no `connect`.
- `cancel` while connecting or asking gives `disconnect`. It pauses only for a trusted iMac.
- `refused(.declined)`, `.version`, `.badSignature` and `.unknown` give no retry, and `found` doesn't connect again until `userConnect`. `.unknown` also gives `forget`.
- `refused(.busy)` gives no retry. The app passes `found` only while the iMac announces `ready`, so the next `found` connects.
- `captureFailed` gives `use(.idle)` with `removeDisplay(after: 0)`, or `keepDisplay` with no other screen. `userConnect` tries again.

- [ ] **Step 1: Write the failing tests**

```swift
func testMiniStaysReachableAfterDisconnect() {
    var p = ConnectionPolicy()
    _ = p.handle(.otherScreens(present: false))
    _ = p.handle(.found(id: "a", trusted: true)); _ = p.handle(.connected)
    XCTAssertEqual(p.handle(.userDisconnect), [.keepDisplay, .use(.idle)])
    _ = p.handle(.lost)
    XCTAssertTrue(p.handle(.found(id: "a", trusted: true)).contains(.connect(id: "a")))
    XCTAssertEqual(p.handle(.connected), [.use(.idle)])
    XCTAssertEqual(p.handle(.userConnect(id: "a")), [.use(.display)])
}
func testDeclinedWaitsForAClick()            // refused(.declined): no .retry; found: no .connect; userConnect: .connect
func testUnknownForgetsAndWaits()            // trusted, refused(.unknown): contains .forget(id: "a"), no .retry; found(trusted: false): no .connect
func testBusyConnectsWhenFree()              // refused(.busy): no .retry; found(trusted: true): .connect
func testBusyAfterDisconnectStaysOff()       // .otherScreens(present: true), paused, found: no .connect
func testCancelPausesOnlyApproved()          // trusted: .disconnect and isPaused; untrusted: .disconnect and not isPaused
func testNoPermissionMeansIdle()             // mayCapture(false), connected: .use(.idle); mayCapture(true): .use(.display)
func testFailedCaptureGoesIdle()             // other screen present: [.removeDisplay(after: 0), .use(.idle)]
func testModeMessagesRoundTrip()             // {"kind":"display"}, "idle", "showDisplay", "hideDisplay"; unknown kind throws .malformed
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "ConnectionPolicyTests|ModeMessageTests"`, expected to fail to compile. Implement, then run again. Expected: all pass, Task 9's own tests included.
- [ ] **Step 3:** Sender: check `CGPreflightScreenCaptureAccess()` before creating the virtual display, and pass `mayCapture`. Pass `userDisconnect` on `hideDisplay` and when the capture stops with `SCStreamError.userStopped`, and `userConnect` on `showDisplay`. Pass `captureFailed` when `VirtualDisplay` is `nil` or the capture stops for another reason, except when the display sleeps, which Task 10 handles.
- [ ] **Step 4:** Receiver: on `idle`, hide the picture and hold no display assertion. On `display`, show it once the first keyframe is complete. Control-Option-Command-D sends `hideDisplay` instead of `goodbye`. `goodbye` now only means that the app quits, and the Mac retries after it as after a lost connection. Accept `showDisplay` and `hideDisplay` only from the iMac, and the others only from the Mac, otherwise `WireError.malformed`.
- [ ] **Step 5:** Check on both Macs: Control-Option-Command-D on the iMac returns its desktop, and nothing reconnects for 30 seconds. Quit the iMac app and open it again: it reconnects by itself.
- [ ] **Step 6:** Add `mode` to `docs/PROTOCOL.md`. Commit together with Task 9 steps 1 to 3.

### Task U3: Status texts

**Files:**
- Create: `CableCore/Sources/CableCore/IMacLink.swift`, `MacLink.swift`, `MacProblem.swift` (same folder)
- Test: `CableCore/Tests/CableCoreTests/IMacLinkTests.swift`, `MacLinkTests.swift`, `MacProblemTests.swift`

**Interfaces:**
- Consumes: `Reason`, `PeerName`, `DisplaySize`
- Produces:

```swift
public struct IMacLink: Equatable, Identifiable {
    public enum Search { case localNetworkRefused, noCable, looking, found, busy }
    public enum Connection: Equatable { case none, asking, connecting, connected, lost, refused(Reason) }
    public enum Picture { case on, notAllowed, failed }
    public var id, name: String
    public var isApproved, isDisplayOff, isControlling: Bool
    public var search: Search; public var connection: Connection; public var picture: Picture
    public var size: DisplaySize
    public var status: LinkStatus { get }
}
public struct LinkStatus: Equatable { public let menu, detail: String; public let action: LinkAction? }
public enum LinkAction: Equatable { case openLocalNetwork, openNetwork, connect, disconnect, cancel, allowScreenRecording, tryAgain
    public var title: String { get } }

public struct MacLink: Equatable, Identifiable {
    public enum State { case notConnected, displayOn, displayOff, controlling }
    public var id, name: String; public var state: State
    public var menu: String { get }      // "MacBook Pro: connected", "…: display off", "…: controlling this iMac", "…: not connected"
    public var detail: String { get }    // as in the UI design
}
public enum IMacNote: Equatable { case localNetwork, noPicture(name: String), displaySize, automaticBrightness
    public var text: String { get } }

public enum MacProblem: CaseIterable { case screenRecording, localNetwork, sharingHere, sharingOnIMac, followFailed, followPaused
    public var menuTitle: String { get }
    public static func first(of present: Set<MacProblem>) -> MacProblem? }
```

`status` follows the table "Status and action" in the UI design, first matching row first. Two rules aren't visible in the table:

- `busy` counts only while `connection` is `.none`, `.connecting` or `.refused(.busy)`. The iMac announces "busy" for this Mac's own connection too.
- "You disconnected the display" needs `isApproved && isDisplayOff`. `.refused(.unknown)` shows as "ready".

`MacProblem.first` returns the first case in the order above. Menu titles: "Allow Screen Recording…", "Allow Local Network…", "Allow Accessibility for sharing…", "Allow Accessibility on the iMac…", "Turn off automatic brightness on the iMac…", "Following is paused…". The four without a missing Screen Recording or Local Network permission are passed in only while sharing or following is switched on.

- [ ] **Step 1: Write the failing tests.** `link(...)` is a helper with these defaults: name "iMac 5K", approved, found, connected, picture on, 2560 x 1440, nothing else true.

```swift
func testConnected() {
    XCTAssertEqual(link().status, LinkStatus(menu: "iMac 5K: connected", detail: "Connected · 2560 × 1440", action: .disconnect))
}
func testNoCableHasNoName()             // .noCable: menu "No cable connection", action .openNetwork
func testDisplayOffWinsOverTheConnection() {
    for connection in [IMacLink.Connection.connecting, .lost, .connected, .none] {
        XCTAssertEqual(link(connection: connection, isDisplayOff: true).status.menu, "iMac 5K: display off")
        XCTAssertEqual(link(connection: connection, isDisplayOff: true).status.action, .connect)
    }
}
func testOwnConnectionIsNotInUse()      // search .busy: connected, asking and lost don't show "in use"; none and refused(.busy) do, with no action
func testControllingWinsOverDisplayOff()
func testRefusals()                     // declined, version, badSignature: their texts, .connect; unknown and not approved: "iMac 5K: ready"
func testMissingPictureNamesTheReason() // notAllowed: "no picture", .allowScreenRecording; failed: "no picture", .tryAgain
func testWaitingForAllow()              // asking, not approved: "iMac 5K: click Allow on the iMac", .cancel
func testNameIsCleaned()                // name "a\nb": menu "a b: connected"
func testMacStates()                    // all four of MacLink, menu and detail
func testFirstProblem()                 // {followPaused, screenRecording}: .screenRecording; empty: nil
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "IMacLinkTests|MacLinkTests|MacProblemTests"`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** Commit: `git add` the six files, then `git commit -m "Add status texts for both apps"`

### Task U4: The Mac's menu and window (instead of Task 9, step 4)

**Files:**
- Create: `Shared/MainWindowController.swift`, `Shared/LoginItem.swift`, `Shared/SettingsPage.swift`, `Sender/SenderModel.swift`, `Sender/SenderApp.swift`, `Sender/SenderView.swift`, `Sender/Permissions.swift`
- Modify: `project.yml` (add `Shared` to both apps), `Sender/main.swift`, `Sender/SenderRun.swift`, `Sender/ReceiverBrowser.swift`

**Interfaces:**
- Consumes: everything from U2 and U3
- Produces:
  - `@MainActor final class MainWindowController: NSObject, NSWindowDelegate { init(title: String, content: some View); func show(); var window: NSWindow { get } }`
  - `@MainActor struct LoginItem { init(_ service: SMAppService); var isOn: Bool { get }; var needsApproval: Bool { get }; func set(_ on: Bool); func turnOnOnce() }`
  - `enum SettingsPage { case network, localNetwork, screenRecording, accessibility, displays, loginItems; func open() }`
  - `enum Permission { case screenRecording, accessibility; var isAllowed: Bool { get }; func request() }`
  - `@MainActor final class SenderModel: ObservableObject { @Published private(set) var iMacs: [IMacLink]; @Published private(set) var problems: Set<MacProblem>; func perform(_ action: LinkAction, on id: String); func forget(_ id: String) }`

- [ ] **Step 1:** `MainWindowController`: `NSWindow` with `[.titled, .closable, .miniaturizable]`, 460 points wide, content in an `NSHostingController`. The height follows the content. If that is more than the screen's visible height, the window has that height and the form scrolls. `setFrameAutosaveName("main")`. `show` sets the activation policy to `.regular`, brings the window to the front and activates the app. Closing sets it back to `.accessory`.
- [ ] **Step 2:** `LoginItem.turnOnOnce` calls `register` only the first time, remembered in `UserDefaults` as `loginItemWasTurnedOn`. A later **off** by the user stays. The model calls it when the first iMac is approved.
- [ ] **Step 3:** `SettingsPage` opens `x-apple.systempreferences:` addresses: `com.apple.preference.security?Privacy_ScreenCapture`, `?Privacy_Accessibility`, `?Privacy_LocalNetwork`, `com.apple.Network-Settings.extension`, `com.apple.Displays-Settings.extension`. Login items use `SMAppService.openSystemSettingsLoginItems()`.
- [ ] **Step 4:** `Permission.request`: the first call shows macOS's question (`CGRequestScreenCaptureAccess`, `AXIsProcessTrustedWithOptions`), later ones open the settings page. **Connect display** also calls it for Screen Recording when that is missing. For Accessibility on macOS 27.3 or later, `SenderView` shows the sheet from the UI design first.
- [ ] **Step 5:** `SenderModel` builds one `IMacLink` for each approved or found iMac. An approved one that isn't found keeps its entry. When an iMac is approved, remove an approved entry with the same name that isn't found. `forget` disconnects, removes the key and the saved display size.
- [ ] **Step 6:** `SenderApp`, started from `main.swift` when no test flag is given: a `MenuBarExtra` in menu style with the content from "On the Mac: menu". Status lines are disabled items. Icon `display`, or `display.trianglebadge.exclamationmark` when Screen Recording, Local Network or a failed picture stops the picture, with the accessibility description "Lendlight, " and the status. An `NSApplicationDelegateAdaptor` shows the window at launch while no iMac is approved, and on `applicationShouldHandleReopen`.
- [ ] **Step 7:** `SenderView`: a `Form` with `.formStyle(.grouped)`, as drawn in "On the Mac: main window". Until U6 and U7, leave out the brightness and sharing rows, and the Accessibility row. **Forget…** uses `confirmationDialog` with **Cancel** as the default. Read permissions once a second while the window is open. Post `AccessibilityNotification.Announcement` when a status changes in the open window.
- [ ] **Step 8:** Check on the MacBook, with the iMac:
  - New installation: the window opens, and connecting works with only the window's own instructions. Restart the Mac: no window opens, and the picture comes back.
  - Every settings button opens its page, on the MacBook's macOS version.
  - Dock icon and app menu show only while the window is open. The window comes back to its place.
  - Cause each status that can be caused by hand: cable out, iMac app closed, **Don't Allow**, Screen Recording off, **Cancel**. Expected: the text and button from the table, in menu and window.
  - Stop the capture from macOS's menu bar controls: the status is "display off", and nothing reconnects.
  - Light and dark mode, VoiceOver through the whole window, and every control by keyboard.
- [ ] **Step 9:** Show Tuan screenshots of the menu and the window, and wait for the OK. Commit: `git add` the files above, then `git commit -m "Add the Mac's menu and main window"`

### Task U5: The iMac's menu, window and bar (with Task 9, step 5)

**Files:**
- Create: `CableCore/Sources/CableCore/BarReveal.swift`, `Receiver/ReceiverModel.swift`, `Receiver/ReceiverApp.swift`, `Receiver/ReceiverView.swift`, `Receiver/PictureBar.swift`
- Modify: `Receiver/main.swift`, `Receiver/StreamReceiver.swift`, `Receiver/PictureWindow.swift`
- Test: `CableCore/Tests/CableCoreTests/BarRevealTests.swift`

**Interfaces:**
- Consumes: `MainWindowController`, `LoginItem`, `SettingsPage`, `MacLink`, `IMacNote`, `ModeMessage`
- Produces:
  - `struct BarReveal { mutating func moved(by distance: Double, at time: TimeInterval) -> Bool }`
  - `@MainActor final class ReceiverModel: ObservableObject { @Published private(set) var macs: [MacLink]; @Published private(set) var notes: [IMacNote]; func showDisplay(_ id: String); func hideDisplay(_ id: String); func forget(_ id: String) }`
  - `@MainActor final class PictureBar { init(name: String, disconnect: @escaping () -> Void); func reveal(); func close() }`

- [ ] **Step 1: Write the failing tests**

```swift
func testBumpDoesNotReveal()        // 15 points at 0, 4 at 0.1: false both times
func testRealMovementReveals()      // 15 points at 0, 6 at 0.4: false, true
func testOldMovementDoesNotCount()  // 15 points at 0, 15 at 0.6: false, false
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter BarRevealTests`, expected to fail to compile. Implement (more than 20 points within the last 0.5 seconds), then run again, expected to pass.
- [ ] **Step 3:** `PictureBar`: a non-activating panel one level above `PictureWindow`, top center, "Showing {name}" and **Disconnect display**. `reveal` shows it and the pointer. Both hide 3 seconds after the last movement, but not while the pointer is on the bar. Watch `mouseMoved` with a local and a global `NSEvent` monitor, only while the picture is on. Escape in `PictureWindow` calls `reveal`. The button sends `hideDisplay`.
- [ ] **Step 4:** `ReceiverApp`, started from `main.swift` when `--loopback` and `--window` are absent: menu, icon and window as in "On the iMac: menu" and "On the iMac: main window", with the same launch, reopen and Dock rules as in U4. The agent from Task 9 step 5 is the `SMAppService` for `LoginItem`. Turn it on once, with the first approval.
- [ ] **Step 5:** `ReceiverView`: one group per approved Mac, the empty states, and the notes. The control switch and the Accessibility row come in U7. Show `displaySize` while the built-in screen isn't at 2560 x 1440 points, and `localNetwork` from U1's listener.
- [ ] **Step 6:** Check whether launchd reopens the iMac app after `kill -9` in the same session in which **Open at login** was first turned on, and again after a login. Record both. If the first fails, let the app started by hand end with code 0 after registering, so that launchd's copy takes over, and check that the picture returns within 5 seconds.
- [ ] **Step 7 (with Task 10):** add `"noPicture"` to the `status` message. The Mac sends it when Screen Recording is missing or the capture failed, and `active` once the picture is back. The iMac then shows the `noPicture` note.
- [ ] **Step 8:** Check on both Macs:
  - Move the iMac's own mouse, and press Escape on its keyboard: the bar and pointer show, then hide after 3 seconds. A nudge of the desk shows nothing.
  - **Disconnect display** on the bar: the iMac's desktop returns, and the Mac says "display off".
  - `--verify` prints only `match` while the bar shows.
  - **Forget…** on the iMac: no question appears by itself within a minute, and the Mac says "ready". **Connect display** there asks once.
  - On the mini with no other screen: disconnect, then **Show {name}'s screen** brings the picture back. Pull the cable in between and repeat.
  - The symbols `display`, `display.trianglebadge.exclamationmark` and `keyboard` exist on the iMac's macOS.
- [ ] **Step 9:** Show Tuan screenshots of the menu, the window and the bar, and wait for the OK. Commit: `git add` the files above, then `git commit -m "Add the iMac's menu, main window and picture bar"`

### Task U6: Brightness row, sheet and indicator (with Task 11)

**Files:**
- Create: `CableCore/Sources/CableCore/FollowSituation.swift`, `IndicatorSegments.swift` (same folder), `Sender/BrightnessSetupSheet.swift`, `Receiver/SettingsHelpPanel.swift`, `Receiver/BrightnessIndicator.swift`
- Modify: `CableCore/Sources/CableCore/BrightnessMessage.swift`, `Sender/SenderModel.swift`, `Sender/SenderView.swift`, `Receiver/ReceiverModel.swift`, `Receiver/StreamReceiver.swift`, `docs/PROTOCOL.md`
- Test: `CableCore/Tests/CableCoreTests/FollowSituationTests.swift`, `IndicatorSegmentsTests.swift`; extend `BrightnessMessageTests.swift`

`Sender/BrightnessSetupWindow.swift` from Task 11 is not created.

**Interfaces:**
- Consumes: `BrightnessMessage`, `MainWindowController.window`, `Permission`
- Produces:
  - `enum FollowSituation: Equatable { case off, following, noScreen, unavailable, unreadable, lidClosed, failed, paused, mayTurnOnAgain; var line: String? { get }; var button: String? { get }; var isEnabled: Bool { get } }`
  - `struct SetupSheetRule { enum Step { case open, close, stay }; init(knownUnreadable: Bool); mutating func switchedOn(); mutating func received(automatic: BrightnessMessage.Automatic, following: BrightnessMessage.Following) -> Step }`
  - `enum IndicatorSegments { static func fill(_ level: Double) -> [Double] }`, 16 values from 0 to 1
  - `BrightnessMessage.hideSettings`, coded as `{"kind":"hideSettings"}`, accepted from both sides

`SetupSheetRule` opens only after `switchedOn`, and only once for it. `failed` opens. `unknown` opens unless `knownUnreadable`. `automatic` going to `off` closes. The first state that settles the switch, `following` with `off`, uses up `switchedOn`, so a later failure doesn't open the sheet.

- [ ] **Step 1: Write the failing tests**

```swift
func testLines()                      // every case: line, button and isEnabled from the UI design; only noScreen and unavailable are disabled
func testSheetOpensOnlyAfterTheSwitch() {
    var r = SetupSheetRule(knownUnreadable: false)
    XCTAssertEqual(r.received(automatic: .on, following: .failed), .stay)
    r.switchedOn()
    XCTAssertEqual(r.received(automatic: .on, following: .failed), .open)
    XCTAssertEqual(r.received(automatic: .on, following: .failed), .stay)
    XCTAssertEqual(r.received(automatic: .off, following: .following), .close)
}
func testLaterFailureStaysQuiet()     // switchedOn, (off, following), then (on, failed): never .open
func testUnreadableOpensOnce()        // unknown after switchedOn: .open; with knownUnreadable: .stay
func testSegments() {
    XCTAssertEqual(IndicatorSegments.fill(0.5625), Array(repeating: 1, count: 9) + Array(repeating: 0, count: 7))
    XCTAssertEqual(IndicatorSegments.fill(0.5625 + 1.0 / 64)[9], 0.25)
    XCTAssertEqual(IndicatorSegments.fill(1), Array(repeating: 1, count: 16))
}
```

Add `hideSettings` to Task 11's `testMessagesRoundTrip`.

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter "FollowSituationTests|IndicatorSegmentsTests|BrightnessMessageTests"`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** `SenderView`: the brightness switch with its line and button, and the Accessibility row for the brightness keys. **Follow Again** sends `noSource`, then `source`. `mayTurnOnAgain` lasts until the window closes. Pass `followFailed` and `followPaused` to `problems`.
- [ ] **Step 4:** `BrightnessSetupSheet` on the main window, as in the UI design. The button switches between **Show the iMac's display settings** (`showSettings`) and **Show the picture again** (`hideSettings`), and changes back when the iMac sends `hideSettings`. Before sending `showSettings`, move the main window to a screen that isn't the virtual one, if it is there. **Done** saves `knownUnreadable` under the iMac's key.
- [ ] **Step 5:** `SettingsHelpPanel` on the iMac: floating, bottom right, with the text and the **Back to {name}** button, which sends `hideSettings`. On `hideSettings` from either side, or when automatic brightness goes off, close it and show the picture.
- [ ] **Step 6:** `BrightnessIndicator`: 280 x 48 points, 140 points above the bottom edge, black at 60 percent, `sun.max.fill` and 16 white segments. It stays 1 second after the last `show` and fades for 0.25 seconds, or not at all with Reduce Motion. One indicator only: a new `show` updates it. It is a layer above the picture in display mode, and a click-through window otherwise.
- [ ] **Step 7:** Check, together with Task 11 step 11:
  - Fallback with the debug flag: turning the switch on opens the sheet. Go through it once with **Back to {name}**, once with **Show the picture again**, and once by turning the setting off.
  - Reconnect with the switch already on and the debug flag set: no window or sheet opens, and the menu and the row show the problem.
  - Hold a brightness key: one indicator, no flicker, and `--verify` prints only `match`.
  - The iMac's automatic changes and following show no indicator.
- [ ] **Step 8:** Add `hideSettings` to `docs/PROTOCOL.md`. Show Tuan screenshots of the row, the sheet and the indicator, and wait for the OK. Commit together with Task 11.

### Task U7: Sharing row, control question and control panel (with Task 12)

**Files:**
- Create: `CableCore/Sources/CableCore/SharingSituation.swift`, `Sender/ControlPanel.swift`
- Modify: `Sender/SenderModel.swift`, `Sender/SenderApp.swift`, `Sender/SenderView.swift`, `Receiver/ReceiverModel.swift`, `Receiver/ReceiverApp.swift`, `Receiver/ReceiverView.swift`, `Receiver/StreamReceiver.swift`
- Test: `CableCore/Tests/CableCoreTests/SharingSituationTests.swift`

**Interfaces:**
- Consumes: `ApprovalWindow`, `ApprovalQuestion.control`, `ScreenEdge`, `TrustedPeers.mayControl`, Task 12's `mode` states
- Produces:
  - `enum SharingSituation: Equatable { case off, needsAccessibility, displayOn, ready(ScreenEdge), asking, refused, noPermissionOnIMac; var line: String? { get } }`
  - `@MainActor final class ControlPanel: NSPanel { init(name: String, connectsDisplay: Bool); var isTypingBlocked: Bool { get set }; func show(on screen: NSScreen) }`
  - On `SenderModel`: `func startControl()`. It does nothing while already controlling

- [ ] **Step 1: Write the failing test**

```swift
func testSharingLines() {
    XCTAssertNil(SharingSituation.off.line)
    XCTAssertEqual(SharingSituation.ready(.right).line, "Push the pointer through the right edge, or press Control-Option-Command-K.")
    XCTAssertEqual(SharingSituation.refused.line, "Turned off on the iMac. Turn it on there in Lendlight Display.")
    // and the other four, as in the UI design
}
```

- [ ] **Step 2:** Run `swift test --package-path CableCore --filter SharingSituationTests`, expected to fail to compile. Implement, then run again, expected to pass.
- [ ] **Step 3:** The Mac's window: the sharing switch with its line. `stopped` and `refused` from the iMac both show as `refused`. The Accessibility row now names both uses. Pass `sharingHere` and `sharingOnIMac` to `problems` while sharing is on.
- [ ] **Step 4:** The Mac's menu: **Control iMac** under **Connect display** while the display is off and the iMac is `ready`, with `.keyboardShortcut("k", modifiers: [.control, .option, .command])` for display. It calls `startControl`, so a press that also reaches the global shortcut does no harm.
- [ ] **Step 5:** `ControlPanel`: a non-activating floating panel, centered under the menu bar, in every space and above full-screen apps, with the texts from the UI design. `isTypingBlocked` puts the password line above the shortcut line. Only Task 12 step 6 makes it key. `connectsDisplay` is for a Mac with no other screen.
- [ ] **Step 6:** The iMac: the control question through `ApprovalWindow`, with the wake and `withdraw` from U1. In the window, **Allow it to control this iMac** shows once `mayControl` isn't `nil`, and the Accessibility row once it is true. In the menu, **Stop {name} controlling this iMac** while controlled. It ends control and sets `mayControl` to false. The menu bar icon is `keyboard` while controlled.
- [ ] **Step 7:** Check, together with Task 12 step 9:
  - The menu item, the shortcut and the edge each start control once, also when the shortcut is pressed with the menu open.
  - The panel shows above a full-screen app and disappears on the way back.
  - **Don't Allow** on the iMac: the Mac's row says so, and no question returns until the switch on the iMac is turned on.
  - **Stop {name} controlling this iMac** with the iMac's own mouse: the Mac has its keyboard back within half a second.
  - A password field active on the MacBook: the panel shows the password line when typing is blocked.
- [ ] **Step 8:** Show Tuan screenshots of the row, the question and the panel, and wait for the OK. Commit together with Task 12.

---

## How to start

The build session carries this out as part of its own milestones. Tell it before Milestone 4 begins:

> Also read docs/superpowers/specs/2026-12-28-lendlight-ui-design.md and docs/superpowers/plans/2026-12-28-lendlight-ui-plan.md. First add the changes listed at the end of the UI design to the existing design and plan. Then do Tasks U1 to U5 together with Tasks 8, 9 and 10 as the table in the UI plan says. U6 belongs to Task 11 and U7 to Task 12.
