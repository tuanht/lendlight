# Lendlight: UI design

Dec 28, 2026 · extends [the design](2026-12-27-lendlight-design.md) and Tasks 8, 9, 11 and 12 of [the build plan](../plans/2026-12-27-lendlight-plan.md)

This describes everything you see of Lendlight: a small menu and one main window on each Mac, the approval windows, the brightness setup sheet and indicator, and the control panel. Where it differs from the existing design or plan, the last section lists the change. “The Mac” is the MacBook or the mini. “{name}” is the other computer's name.

## Intent

Lendlight should be invisible on most days: plug in the cable and the screen is there. The UI is for the first setup, for the few settings, and for saying plainly what is wrong.

**What Tuan decided:**

- Plain native macOS
- Small menus
- A main application window, laid out as one page

Everything else here is a proposal. The ones most worth checking are under "Calls to check".

**Goals**

- Every state that stops the picture says what to do next, in one line and with one button where a button can help.
- First setup needs no README: open both apps, connect, click **Allow**, and allow Screen Recording when asked.
- After setup, a normal day needs no window and no click.

**Not goals:** themes, custom colors or controls, a size picker (sizes are chosen in System Settings), notifications, translations, and an onboarding tour. Statistics were on this list until December 30, 2026: [the performance design](2026-12-30-performance-design.md) puts a few in the main window.

**It has failed if** a window appears by itself during normal work, the picture is missing with no reason shown, or you get stuck behind the picture on the iMac.

## Approaches

| Approach | Gain | Cost |
| --- | --- | --- |
| **One page (chosen)** | Everything visible at once, and a problem shows beside its setting | Gets long if many settings are added |
| Sidebar with pages | Room to grow | With about six settings, most pages are nearly empty |
| Window for setup only | Daily switches are one click away in the menu | The menu is no longer small |

## Look

- Standard controls, system font, system accent color, light and dark mode as macOS sets them. The window is a grouped form, as in System Settings.
- Status is always written in words. Color or a symbol only repeats it.
- A problem line has a yellow `exclamationmark.triangle.fill` symbol before the text.
- The menu bar icon is the system symbol `display`, on both Macs. With a problem that stops the picture, it is `display.trianglebadge.exclamationmark`. On the iMac it is `keyboard` while a Mac controls it.
- Names come from the other computer. Before showing one, remove line breaks and control characters and cut it to 40 characters. An empty name shows as "Unknown Mac".

## On the Mac: menu

```
iMac 5K: connected
Disconnect display
──────────────────
Open Lendlight…
Quit Lendlight
```

- The first line is status text and can't be clicked. The second is the one action that fits the state.
- With the display off and sharing ready, **Control iMac** is added under **Connect display**, with ⌃⌥⌘K shown beside it. It starts control, like the shortcut.
- If something needs you, one problem line follows, for example **Allow Screen Recording…**. It opens the main window. Only the first problem in this order is shown: Screen Recording, Local Network, sharing, following. Sharing and following count only while they are switched on. The missing permission for the brightness keys alone shows only in the window.
- If several iMacs are found, each has its own status and action.

## On the Mac: main window

```
┌ ● ● ○  Lendlight ─────────────────────────────┐
│ ┌───────────────────────────────────────────┐ │
│ │ iMac 5K              [Disconnect display] │ │
│ │ Connected · 2560 × 1440         [Forget…] │ │
│ └───────────────────────────────────────────┘ │
│ ┌───────────────────────────────────────────┐ │
│ │ Unify brightness                     ( ○) │ │
│ ├───────────────────────────────────────────┤ │
│ │ Share keyboard and trackpad          (● ) │ │
│ │ Works while the display is disconnected.  │ │
│ ├───────────────────────────────────────────┤ │
│ │ Open at login                        (● ) │ │
│ └───────────────────────────────────────────┘ │
│  Permissions                                  │
│ ┌───────────────────────────────────────────┐ │
│ │ Screen Recording                  Allowed │ │
│ │ Shows the picture on the iMac.            │ │
│ ├───────────────────────────────────────────┤ │
│ │ Accessibility                    [Allow…] │ │
│ │ For the brightness keys and sharing.      │ │
│ └───────────────────────────────────────────┘ │
└───────────────────────────────────────────────┘
```

**Behavior**

- It is 460 points wide, as tall as its content, and not resizable. It can be closed and minimized, and it remembers its place. If the content is taller than the screen, it scrolls.
- It opens from the menu, when you open the app again in Finder, and at launch while no iMac has been approved yet. It never opens at login after that.
- Closing it leaves the app running. The Dock icon and the normal menu bar show only while it is open.
- Changes apply at once. There is no Save button.

**One group per iMac,** approved or found, each with its status, its button and, once approved, **Forget…**. Normally there is one. A reinstalled iMac app has a new key and counts as a new iMac. When it is approved, it replaces an old entry with the same name that isn't found any more. The settings below apply to every iMac.

**Status and action.** The same state gives the menu line, the window's second line and the button. The first matching row counts.

| State | Menu, after “{name}: ” | Window | Button |
| --- | --- | --- | --- |
| Local network access refused | "Local network not allowed" (no name) | "Lendlight can't look for the iMac. Allow it under Local Network." | **Open Settings…** |
| No direct cable | "No cable connection" (no name) | "Connect the Thunderbolt cable. If it's already in, check Thunderbolt Bridge in Network settings." | **Open Network Settings…** |
| Cable, but no iMac found | "Looking for the iMac…" (no name) | "Open Lendlight Display on the iMac." | None |
| iMac used by another computer | "in use" | "Another computer is using this iMac." | None |
| Controlling the iMac | "controlling" | "You're controlling this iMac." | **Connect display** |
| Approved, and you disconnected the display | "display off" | "Display off" | **Connect display** |
| Waiting for the first approval | "click Allow on the iMac" | "Click Allow on the iMac. Its screen may need to be unlocked first." | **Cancel** |
| Connecting for the first time since the cable went in | "connecting…" | "Connecting…" | **Cancel** |
| Lost after being connected | "reconnecting…" | "Reconnecting…" | **Disconnect display** |
| Declined on the iMac | "declined" | "The iMac didn't allow this Mac." | **Connect display** |
| Versions don't match | "update needed" | "Install the same version of Lendlight on both Macs." | **Connect display** |
| Identity check failed | "couldn't be verified" | "The iMac couldn't be verified. Try again, or forget it and connect once more." | **Connect display** |
| Connected, Screen Recording missing | "no picture" | "Allow Screen Recording to show the picture." | **Allow…** |
| Connected, but macOS can't create or capture the screen | "no picture" | "macOS couldn't start the iMac's screen." | **Try again** |
| Connected, picture on | "connected" | "Connected · 2560 × 1440", with the present size | **Disconnect display** |
| Found, not approved | "ready" | "Ready. The iMac asks once before the first connection." | **Connect display** |

An approved iMac that isn't found keeps its name in the window, with the "No direct cable" or "Looking" text under it.

- **Display off comes before the connection's own state.** With sharing on, the connection goes on in the background, and that shows only in the line under the sharing switch.
- **Cancel** closes the connection, and the question on the iMac disappears. For an approved iMac it then counts as **Disconnect display**, so the Mac doesn't connect again at once. An iMac that isn't approved goes back to "ready".
- **Without Screen Recording,** no virtual screen is created, so no window can get lost on it. The connection stays open and the iMac shows its own desktop. macOS's question appears on the first click on **Connect display**.
- **If the permission is taken away later,** or capture fails, the iMac shows its own desktop as well. The virtual screen is removed, or kept if the Mac has no other screen.
- **Stopping the capture from macOS's own menu bar controls** counts as **Disconnect display**.
- **A Mac with no other screen,** such as a mini, stays connected after **Disconnect display** even with sharing off. Its own menu can't be seen then, so **Show {name}'s screen** on the iMac has to work.

**Only a click makes the iMac ask.** When an approved Mac connects by itself and the iMac no longer knows it, the iMac refuses without a question. The Mac then drops its approval too and shows "ready".

**After a refusal,** the Mac doesn't try again by itself. It waits for **Connect display**. An iMac in use is the exception: the approved Mac connects when the iMac becomes free, unless you had disconnected the display.

**Unify brightness.** The line under the switch:

| Situation | Line | Button |
| --- | --- | --- |
| Off, or following | None | |
| No built-in screen | "This Mac has no built-in screen." The switch is greyed out | |
| macOS doesn't offer the needed functions | "Not available on this version of macOS." The switch is greyed out | |
| Connected to an iMac whose app is too old for this | "Update Lendlight Display on the iMac to use this." The switch is greyed out, and keeps its setting | |
| The iMac's setting can't be read | "Lendlight can't check the iMac's automatic brightness. Make sure it's off there." Following goes on | **Show How…** |
| Lid closed | "Continues when the lid is open." | |
| The iMac's automatic brightness couldn't be turned off | "Turn off automatic brightness on the iMac first." | **Show How…** |
| You turned it on while following | "Paused, because the iMac's automatic brightness was turned on." | **Unify Again** |
| Switched off after you had turned the iMac's off by hand | "You can turn the iMac's automatic brightness on again." Until the window closes | |

**Share keyboard and trackpad.** The line under the switch:

| Situation | Line | Button |
| --- | --- | --- |
| Off | None | |
| Accessibility missing on this Mac | "Needs Accessibility, below." | |
| Display on, or no iMac connected | "Works while the display is disconnected." | |
| Ready | "Push the pointer through the {side} edge, or press Control-Option-Command-K." | |
| The iMac is asking | "Click Allow on the iMac." | |
| Refused, or stopped on the iMac | "Turned off on the iMac. Turn it on there in Lendlight Display." | |
| Accessibility missing on the iMac | "On the iMac, allow Lendlight Display under Accessibility." | |
| Ready, but another app has the shortcut | "Push the pointer through the {side} edge." | |
| Ready, but macOS doesn't let Lendlight watch the pointer | "Press Control-Option-Command-K, or choose Control iMac in the menu." | |
| Ready, but neither works | "Choose Control iMac in the menu." | |
| The iMac is ready, but this Mac couldn't start its part | "Sharing couldn't start. Turn it off and on again." | |
| The iMac's app is too old for it | "Update Lendlight Display on the iMac to use this." | |

**Open at login** is turned on once, when the first iMac is approved, because connecting must not need a click each day. After that it stays as you set it. If macOS wants it approved, the line says "Allow it under Login Items in System Settings." with **Open Settings…**.

**Permissions** are checked once a second while the window is open. An allowed one shows "Allowed".

- **Screen Recording:** **Allow…** shows macOS's own question the first time, and opens the settings page after that. The line then adds "If macOS asks, choose Quit & Reopen."
- **Accessibility:** the same. From macOS 27.3, the button opens a sheet first: "macOS now lists this under System & App Protection Override. Choose Lendlight there, then **Bypass System Protections**. macOS shows a strong warning, because this lets an app see and change what you type and click. Lendlight uses it only for the brightness keys and for controlling the iMac." Buttons: **Open Settings** and **Not Now**.
- As the existing plan says, macOS's question for Accessibility also appears once after the first connection.

**Forget…** asks: "Forget “{name}”? Lendlight disconnects and won't connect by itself again. Your display size for this iMac is forgotten too." Buttons: **Forget** and **Cancel**, with Cancel as the default.

## If the app can't open

Without the key in the login keychain, neither app can start. It then shows one alert and quits after the click:

- **Title:** "Lendlight can't open"
- **Text:** "macOS didn't let it read its key in your login keychain. With this key, this Mac proves to the iMac who it is." and, as a second paragraph, "Open Keychain Access and unlock the login keychain, then open Lendlight again. If macOS asks whether Lendlight may use the keychain, allow it."
- **Button:** **Quit**

On the iMac it says "Lendlight Display" instead, and "this iMac proves to your Mac who it is."

## Brightness setup sheet (on the Mac)

```
┌───────────────────────────────────────────────┐
│ Turn off automatic brightness on the iMac     │
│                                               │
│ Lendlight couldn't turn it off by itself.     │
│ Otherwise both Macs would try to set the      │
│ iMac's brightness.                            │
│                                               │
│ 1. Click the button below. The picture hides, │
│    and Display settings open on the iMac.     │
│ 2. With the iMac's own mouse, turn off        │
│    “Automatically adjust brightness”.         │
│                                               │
│    [Not Now]  [Show the iMac's display settings] │
└───────────────────────────────────────────────┘
```

- It is a sheet on the main window. It opens by itself only as the direct result of turning the switch on in that window. If the problem appears later, only the lines in the window and menu say so, and **Show How…** opens the sheet.
- After the button is clicked, the sheet stays and the button becomes **Show the picture again**, so you aren't stuck if the iMac has no mouse at hand. If you click **Back to {name}** on the iMac instead, the button changes back.
- It closes by itself once the setting is off, and following starts.
- If the setting can't be read, the first sentence is "Lendlight can't check this setting." and **Done** replaces **Not Now**. Following has already started then, as in the existing plan. **Done** only closes the sheet, and it doesn't open by itself for that iMac again.
- If the main window is on the iMac's picture, it moves to one of the Mac's own screens before the picture hides.

On the iMac, meanwhile, a small floating panel sits at the bottom right of the screen: "Turn off “Automatically adjust brightness”. The picture then comes back." with a **Back to {name}** button. If the setting can't be read, the picture can't come back by itself, and the last sentence is "Then click Back to {name}."

## Control panel (on the Mac)

```
        ┌──────────────────────────────────────────┐
        │  Controlling iMac 5K                     │
        │  Control-Option-Command-K brings you back│
        └──────────────────────────────────────────┘
```

- A small floating panel, centered under the menu bar on the screen where the pointer left. It shows for as long as you control the iMac, in every space and above full-screen apps.
- It has no buttons, because the Mac's pointer is hidden then. It takes the focus only for the password case in Task 12 step 6.
- If typing still doesn't get through, the second line is replaced by a problem line: "A password field on this Mac is holding the keyboard. The trackpad works, but typing doesn't reach the iMac." and the shortcut line moves below it.
- On a mini with no other screen, the shortcut line is "Control-Option-Command-K connects the display again."

## On the iMac: menu

```
MacBook Pro: connected
Show MacBook Pro's screen
──────────────────
Open Lendlight Display…
Quit Lendlight Display
```

- **Show {name}'s screen** appears while that Mac is connected with its display off.
- While a Mac controls the iMac, **Stop {name} controlling this iMac** is added. It ends control at once and turns off the switch in the window.
- One problem line can follow, for Local Network, for Accessibility if control is allowed, or for automatic brightness that couldn't be turned back on.

## On the iMac: main window

```
┌ ● ● ○  Lendlight Display ─────────────────────┐
│ ┌───────────────────────────────────────────┐ │
│ │ MacBook Pro               [Show its screen]│ │
│ │ Connected · display off                   │ │
│ ├───────────────────────────────────────────┤ │
│ │ Allow it to control this iMac        (● ) │ │
│ │ With its keyboard and trackpad.           │ │
│ ├───────────────────────────────────────────┤ │
│ │                                 [Forget…] │ │
│ └───────────────────────────────────────────┘ │
│ ┌───────────────────────────────────────────┐ │
│ │ Open at login                        (● ) │ │
│ ├───────────────────────────────────────────┤ │
│ │ Accessibility                    [Allow…] │ │
│ │ Lets an allowed Mac type and click here.  │ │
│ └───────────────────────────────────────────┘ │
└───────────────────────────────────────────────┘
```

It behaves like the window on the Mac: same width, same Dock rule. In both apps, it opens when the user opens the app, but not at login. The Dock icon also shows while the picture does, and a click on it then goes to the picture.

- **One group per approved Mac.** Status is one of "Connected", "Connected · display off", "Controlling this iMac" or "Not connected". The button is **Show its screen** with the display off, and **Disconnect display** with it on.
- **No Mac approved yet:** the group says "Open Lendlight on your Mac and click Connect display." With no direct cable, it says "Connect the Thunderbolt cable." On the Mac, "Open Lendlight Display on the iMac." is followed by "If it's open, check its window there."
- **Allow it to control this iMac** shows once that Mac has asked. Turning it on again later doesn't ask again.
- **Accessibility** shows once a Mac may control the iMac.
- **Open at login** is turned on once, when the first Mac is approved.
- **Forget…** asks: "Forget “{name}”? It has to ask again before it can use this iMac." with **Forget** and **Cancel**.
- **Notes,** shown at the top only when they apply:
  - "Your Mac can't find this iMac. Allow Lendlight Display under Local Network." with **Open Settings…**, when macOS reports that access is refused. This also shows as the problem line in the menu
  - "{name} can't show its screen. Allow Screen Recording there. If it has no other screen, plug one in or use Screen Sharing."
  - "Set this iMac's display to Default for a sharp picture." with **Open Display Settings…**
  - "Turn on automatic brightness in Display settings." with the same button

## The picture on the iMac

The picture is a normal full-screen app in a space of its own. The iMac's desktop and its other apps stay as they were.

- When the picture starts, macOS moves to the new space as for any other app. When it ends, the space goes away and the desktop is back. If you are in another space then, you stay there.
- Swiping between spaces, Mission Control and Command-Tab work as usual. In another space, the Mac stays connected, and the newest picture is there when you come back.
- In the picture's space, the menu bar and the Dock are hidden completely. They don't slide in at the edges, so the menu bar never covers the bar described below. The window has no title bar.
- The iMac's pointer is hidden there from the start. It shows only with the bar, for a question, and in every other space or app.
- On a locked iMac, full screen starts after you unlock.
- If macOS refuses full screen three times, the picture covers the desktop in every space instead.

## Leaving the picture on the iMac

The picture's space has no menu bar, so the iMac's own mouse and keyboard need another way out.

```
        ┌────────────────────────────────────────────┐
        │ Showing MacBook Pro    [Disconnect display] │
        └────────────────────────────────────────────┘
```

- Moving the iMac's own mouse by more than 20 points within half a second, or pressing Escape on its own keyboard, shows this bar at the top center, and the iMac's pointer. Both hide 3 seconds after the last movement.
- The bar belongs to the picture's space. Moving the mouse in another space doesn't show it, and it hides when you leave.
- The button does the same as **Disconnect display** on the Mac, so the Mac doesn't reconnect by itself.
- Control-Option-Command-D, from Task 6, does the same while the picture is in front. So does leaving full screen by hand, with Control-Command-F for example. Escape only shows the bar.
- The bar is a window above the picture, so it never changes the picture itself, and `--verify` isn't affected.

## Approval windows (on the iMac)

```
┌─────────────────────────────────────┐   ┌─────────────────────────────────────┐
│               [icon]                │   │               [icon]                │
│  Let “MacBook Pro” use this iMac    │   │  Let “MacBook Pro” control this     │
│  as its display?                    │   │  iMac with its keyboard and         │
│                                     │   │  trackpad?                          │
│  It then connects by itself when    │   │  It will be able to type and click  │
│  the cable is in.                   │   │  in every app here.                 │
│                                     │   │                                     │
│   [Don't Allow]        [Allow]      │   │   [Don't Allow]        [Allow]      │
└─────────────────────────────────────┘   └─────────────────────────────────────┘
```

- Both use one layout, like a macOS alert: centered, above other windows, in every space.
- Return does nothing, so a key pressed while you type can't approve a Mac. Escape means **Don't Allow**, once the window has been clicked. The window doesn't take the focus when it appears.
- When a question appears, the iMac's screen wakes. On a locked iMac, the question is there after you unlock.
- It stays until you answer. It closes without an answer if the Mac cancels or the connection ends, and nothing is saved then.
- There is one question at a time. A second computer gets "in use" meanwhile.
- After **Allow** on the control question, macOS's own Accessibility question follows if it's needed.

## Brightness indicator (on the iMac)

```
              ┌──────────────────────────────────┐
              │  ☀  ▮▮▮▮▮▮▮▮▮▯▯▯▯▯▯▯             │
              └──────────────────────────────────┘
```

- 280 × 48 points with rounded corners, centered, 140 points above the bottom edge. Black at 60 percent with white symbol and segments, the same in light and dark mode.
- 16 segments. A quarter step fills a quarter of a segment.
- It appears at once, stays for 1 second after the last key press, then fades out over 0.25 seconds. With Reduce Motion on, it disappears without fading. Holding a key keeps one indicator and doesn't stack several.
- It appears only for a key press, never when the iMac follows the MacBook by itself.
- With the picture on, it is a layer above it. With the display off, it is a small window that lets clicks through.

## Accessibility

- Every control works with the keyboard and has a VoiceOver label. A switch's label includes the line under it.
- The indicator and the menu bar icon have descriptions, such as "Lendlight, connected".
- A status change in an open window is announced by VoiceOver.

## Left to the builder

- Exact spacing, as long as the standard form style is used.
- How the state is split between types, as long as the choice of texts and buttons is plain logic in `CableCore`, with tests.
- An equivalent system symbol, if one named here is missing on macOS 13.

## Calls to check

1. **Leaving the picture:** a bar appears when you move the iMac's own mouse. The menu item in the existing plan can't be reached.
2. **Open at login turns itself on** with the first approval, on both Macs.
3. **The brightness sheet doesn't pop up later.** The existing design opens it whenever switching fails.
4. **Switches moved from the menus to the window:** following, sharing, **Open at login** and **Forget**. Only connecting, starting or stopping control, and a problem line stay in the menus.
5. **After Don't Allow or Forget…,** the Mac waits for your click instead of asking again.
6. **Stopping the capture in macOS** counts as **Disconnect display**.
7. **A mini with no other screen stays connected** after **Disconnect display**, so the iMac can bring the picture back.

## Changes needed in the existing design and plan

None of these files were edited. The build session should apply these when it reaches the task.

**Design**

1. "Follow the MacBook's brightness" (now "Unify brightness") and "Share keyboard and trackpad" are described as being in the Mac's menu. They move to the main window.
2. "Brightness" says that a window opens with instructions. It becomes a sheet, which opens by itself only right after you turn the switch on.
3. "Parts" lists only menu bar apps. Add a main window to both.
4. "Discovery and connecting" should add: after **Don't Allow** or **Forget…**, the iMac asks again only when you click on the Mac.
5. "Discovery and connecting" should add that a Mac with no other screen stays connected after **Disconnect display**.

**Plan**

1. **Task 8, step 5:** the approval window follows this document. Wake the iMac's screen when it asks, and close the window when the connection ends.
2. **Task 8, steps 3 and 4:** the listener and `ReceiverBrowser` also have to report that local network access was refused.
3. **Task 8, handshake:** `hello` gets a field `mayAsk`, true only after a click. For an unknown Mac without it, the iMac answers with the new reason `unknown` and shows no window. The Mac then removes that iMac from its approved ones.
4. **Task 9, `ConnectionPolicy`:** add a refusal event. `declined`, `version`, `badSignature` and `unknown` stop all retries until `userConnect`. `busy` waits until the iMac is announced as `ready`.
5. **Task 9, `mode` messages earlier:** `display`, `idle` and `showDisplay` move here from Task 12, and `{"kind":"hideDisplay"}` from the iMac is new. The Mac handles it like `userDisconnect`. Without it, the Mac reconnects at once.
6. **Task 9, `ConnectionPolicy`:** with no other screen, `userDisconnect` keeps the connection in `idle` instead of closing it, and a paused Mac still connects, in `idle`. With another screen, the Task 9 rules stay. `use(Mode)` is therefore needed in Task 9.
7. **Task 9, steps 4 and 5:** the menus shrink as described, and both apps get a main window. **Disconnect display** leaves the iMac's menu for the bar.
8. **Task 9, Screen Recording:** the released app has to check it before it creates the virtual display. Today only a test mode checks it. Until it is allowed, the mode is `idle`.
9. **Task 9, step 5, to check:** launchd may watch only a copy that it started itself. If so, the iMac app isn't reopened after a crash in the session in which **Open at login** was turned on.
10. **Task 6, step 4:** Control-Option-Command-D closes only the window. From Task 9 on it must also send `hideDisplay`.
11. **Task 10, `status` message:** add `"noPicture"`, sent when Screen Recording is missing or capture fails. The iMac then shows its own desktop and the note.
12. **Task 11, step 7:** **Allow brightness keys…** moves from the menu to the permission row.
13. **Task 11, step 9:** the setting, its lines and the instructions move to the main window. `Sender/BrightnessSetupWindow.swift` becomes `Sender/BrightnessSetupSheet.swift`.
14. **Task 11, messages:** add `{"kind":"hideSettings"}`. The Mac sends it for **Show the picture again**, and the iMac sends it when **Back to {name}** is clicked.
15. **Task 12, step 8:** the switches and hints move to the windows. The menus get **Control iMac**, and **Stop {name} controlling this iMac**.
