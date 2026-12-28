# Lendlight: design

Dec 27, 2026 · @Tuan Ha

Lendlight is a pair of small Mac apps that turn the 2019 iMac 5K into a screen for the M1 MacBook Pro or the M1 Mac mini over one Thunderbolt cable. Below, “the Mac” means whichever of those two is sending the picture. The picture skips video encoding, and the brightness keys work on the iMac too. The design was approved on December 27, 2026. The brightness section was added on December 28, and its details are proposals. Nothing is built yet.

## What version 1 does

- **Screen:** one extended 5K display that adds to the MacBook’s own screen, or is the mini’s only one (5120 × 2880, shown as 2560 × 1440 Retina) at up to 60 fps.
- **Color:** full 8-bit color for normal desktop work. Heavy motion may drop to reduced color for a moment.
- **Discovery:** the iMac appears in the Mac’s menu by itself when the cable is plugged in.
- **Auto-connect:** after the first approval, the two reconnect without a click.
- **Lock screen:** visible on the iMac, so you can see what you type when unlocking.
- **Brightness keys:** they change whichever screen the pointer is on.
- **Automatic brightness:** the iMac can follow the MacBook’s. This setting is off by default.

**Left out of version 1:** sound, keyboard and mouse sharing, Wi-Fi, a Linux sender, 10-bit, HDR, more than one iMac, and the login screen after a restart.

**It has failed if** GPU use on the Mac is no better than TargetBridge, the iMac’s brightness ever jumps to a level you didn’t choose, or connecting needs manual steps each day.

## Approaches

| Approach | Gain | Cost |
| --- | --- | --- |
| **New Swift apps (chosen)** | Full color, only the features you need, small enough to maintain | Most work; the capture and link code must be proven first |
| Build on OpenDisplay’s raw mode | Discovery and reconnecting already exist; 59 to 60 fps reported at 5K | Reduced color, a much larger app to work in, and the raw mode is an unmerged change that conflicts with the main code |
| Buy DisplayBridge | Works today, $29 once, 7-day trial | Standard color by default; its 10-bit mode runs at about 30 fps at 5K |

Lendlight is free and open source under GPL-3.0. That lets it reuse proven parts of OpenDisplay, such as the virtual display code, with credit. Anyone who distributes a changed version has to share their source too.

## How a frame travels

1. The Mac creates a virtual 5K display, so macOS treats the iMac as a real monitor.
2. ScreenCaptureKit delivers each new frame in full color, with a list of the areas that changed.
3. The Mac cuts those areas into 64-pixel tiles, compresses them losslessly with LZ4, and sends them over TCP.
4. The iMac keeps the last full picture, replaces the changed tiles, and draws the result with Metal.

If nothing changed, nothing is sent. If the cable falls behind, the Mac skips to the newest frame instead of building a queue.

## Color and speed

Full color at 5K60 does not fit the cable on every frame, which is why only changes are sent. These are calculated limits for sending whole frames with no compression:

| Usable link speed | Full color (354 Mbit per frame) | Reduced color, 4:2:0 (177 Mbit per frame) |
| --- | --- | --- |
| 10 Gbit/s | 28 fps | 56 fps |
| 17 Gbit/s | 48 fps | 96 fps |

- **Normal work:** typing, windows and scrolling go in full color whenever the changes fit.
- **Full-screen motion:** when changes don’t fit for several frames in a row, the Mac switches to reduced color. macOS then delivers the frames in reduced color directly, and the iMac’s GPU converts them for display, so neither processor does that work. The goal is 5K at close to 60 fps, which needs about 11 Gbit/s.
- **When motion stops:** the whole picture is sent again in full color within about half a second.
- **Matching the iMac:** the Mac captures in Display P3 and labels frames that way. The iMac’s own color profile then handles the final step.

Reported speeds for Thunderbolt networking range from about 10 to 20 Gbit/s. Your own cable and Macs must be measured first.

## Discovery and connecting

1. The iMac app starts at login and announces itself with Bonjour, on direct cable connections only and never on Wi-Fi.
2. The Mac’s menu bar app lists it by name, for example “iMac 5K, ready”.
3. The first time, you click the iMac’s name on the Mac, then click **Allow** once on the iMac.
4. Both Macs save each other’s key. From then on, plugging in the cable or waking the Macs connects them.

| Situation | What happens |
| --- | --- |
| Cable unplugged | The iMac returns to its own desktop. The Mac keeps the virtual screen for 10 seconds, then moves its windows to its other screen. With no other screen, as on a mini, it keeps the virtual one |
| Connection lost | Noticed within 3 seconds, then retried until it works |
| You click Disconnect | Auto-connect pauses until you click Connect |
| No direct cable connection found | The menu says so and points to network settings |
| Unknown computer connects | Refused until you click Allow on the iMac |

## Brightness

The brightness keys always work on the iMac. Following the MacBook’s automatic brightness is a setting that starts off.

### Brightness keys

When you press a brightness key with the pointer on the iMac, the Mac’s app catches it and sends it over the cable, so the MacBook doesn’t change. The iMac moves by one of 16 steps and shows an indicator. With Shift and Option held, it moves by a quarter step. With the pointer on the MacBook, the keys work as they do now.

The keys need the Accessibility permission for Lendlight on the Mac. Without it, they keep changing the MacBook.

### Following the MacBook’s automatic brightness

“Follow the MacBook’s brightness” is in the menu of the Mac’s app, because the iMac’s own menu is hidden behind the picture.

1. When you turn it on, the iMac’s app notes the iMac’s level and automatic setting on disk. Then it turns the iMac’s own automatic brightness off, because two light sensors would pull against each other.
2. It checks that the change worked. The iMac then eases to the MacBook’s level over about a second, and does so again each time the MacBook’s level changes.
3. When following ends, the iMac gets its earlier automatic setting back.

If the app can’t turn it off, a window on the Mac shows how to turn off “Automatically adjust brightness” by hand. Its button **Show the iMac’s display settings** hides the picture and opens that page on the iMac. Following starts by itself once the setting is off.

While following, a brightness key press on the iMac becomes your adjustment. It stays on top of later automatic changes and after reconnecting.

| Situation | What happens |
| --- | --- |
| The setting is off | The iMac’s automatic brightness stays as you have it. Only you or macOS changes the iMac’s level |
| The app can’t turn the iMac’s automatic brightness off | The instructions open, and the iMac doesn’t follow yet. The keys still work |
| You turn the iMac’s automatic brightness on yourself while following | Following pauses, and the menu says so. The app doesn’t turn it off again until you click that line |
| Following, and the room gets darker or brighter | Both screens change |
| Following, and you press a key with the pointer on the MacBook | Only the MacBook changes |
| Following, and you drag the MacBook’s brightness slider | The iMac follows, because macOS doesn’t tell the app whether you or the light sensor moved it |
| MacBook with its lid closed | The iMac gets its automatic setting back until the lid opens, and the keys still work |
| Mac mini | The setting is greyed out, because there is no level to follow. The keys still work |
| Disconnect, or the cable is out for 10 seconds | After following, the iMac gets back the level and automatic setting it had before. Otherwise it keeps the level you chose |
| The iMac app crashes | It opens again by itself and does the same |

- **The iMac’s automatic setting:** the app changes it only while the iMac follows the MacBook. With following off, or with the mini, it never touches it.
- **No fixed level:** the apps never send a level of their own. TargetBridge starts at 100% and sends that on each connection, which explains the jump to full brightness.
- **Same level, same look:** Apple rates the iMac and every M1 MacBook Pro at 500 nits, so both start at the same slider position. If they don’t look alike, your first adjustment corrects it.
- **Never black:** Lendlight keeps the iMac at least one step above its lowest level.
- **On the MacBook:** “Automatically adjust brightness” has to be on there, or there are no automatic changes to follow.

## Sleep and lock

- **While in use:** the iMac app stops the iMac from going to sleep.
- **Mac locked:** on mains power, the lock screen stays visible for 10 minutes, then both screens sleep. This time can be changed. On battery, macOS’s own sleep times apply.
- **Waking:** a key press, or opening the MacBook’s lid, wakes its display, and the picture returns.
- **After a restart:** you log in on the MacBook’s own screen, or on a screen plugged into the mini. The iMac has to be logged in to its own account.

### What differs between the two Macs

- **MacBook on its charger:** keep the MacBook on its charger, using another port. The app works on battery, but driving a 5K screen will drain it faster.
- **MacBook with the lid open:** this is the supported way to use version 1.
- **MacBook with the lid closed:** not promised. macOS supports it with a real monitor and a charger, but sources disagree on whether a virtual display is enough. The plan tests it, and the app won’t switch off the MacBook’s sleep to force it.

* **Mini, first setup:** it needs another screen once, to install the app, grant permissions and choose the iMac. A plugged-in monitor or Screen Sharing works.
* **Mini after a restart:** nothing shows on the iMac until you log in. Type the password without seeing it, or plug in a screen. If FileVault is on, its unlock screen has the same limit.

The iMac could show the login screen in a later version. An Apple engineer confirms capture works there from macOS 14.4, but a virtual display that early is untested. It would help the mini most. FileVault’s unlock screen comes before macOS starts, so no app can show it.

## Parts

| Part | Runs on | Job |
| --- | --- | --- |
| Sender | MacBook Pro or Mac mini, macOS 14 or later | Menu bar app, virtual display, capture, change tiles, connection, reading brightness and catching its keys |
| Receiver | iMac, macOS 13 or later | Announces itself, approves the Mac, draws the full-screen picture, sets the iMac’s brightness |
| Shared code | Both | Message format, tile packing, keys, reconnect and brightness rules |
| Link test | Both | Command-line tool for speed and delay, kept for troubleshooting |

Version 1 is all Swift, in one Xcode project, using Apple’s frameworks only. The message format is written down separately and holds nothing Mac-only, so a Linux sender can use the same iMac app later.

## Order of work

1. **Link test:** measure speed and delay both ways over your cable. Below 8 Gbit/s, stop and rethink. At 11 or more, full-screen motion at 5K and 60 fps is a promise. In between, go on, but expect about 40 to 55 fps when the whole screen changes.
2. **Bare picture:** virtual display, whole frames, simple window on the iMac. Compare the Mac’s GPU use with TargetBridge doing the same work. If it isn’t clearly lower, stop here.
3. **Changed areas in full color:** tiles, LZ4, and the switch to reduced color for heavy motion.
4. **Daily use:** discovery, approval, auto-connect, lock, sleep and the menu bar app.
5. **Brightness:** the keys, then following the MacBook. It starts with a short test on the real Macs, because it relies on private Apple functions.

Steps 1 and 2 are the real test of the idea, and they come before any polish.

## How we’ll know it works

These targets are proposals to adjust after step 2. Version 1 is ready only when both the MacBook Pro and the Mac mini pass them.

| Check | Target |
| --- | --- |
| Still picture | Every pixel received equals the pixel captured |
| Normal desktop work | 55 fps or more while scrolling a full-screen page |
| Full-screen motion | 55 fps or more at 5K in reduced color, if the link reaches 11 Gbit/s |
| Delay added | Under 30 ms |
| Mac’s GPU use | Clearly below TargetBridge in the same test |
| Reconnect after cable or wake | Under 5 seconds, 20 times in a row |
| Long run | 8 hours with no growing memory use or delay |
| Brightness following, when on | The iMac settles within 2 seconds of a change on the MacBook, with no visible jump or flicker |
| Brightness keys | The iMac reacts within 0.2 seconds, and the MacBook’s brightness doesn’t move |
| Brightness afterwards | After following, the earlier level and automatic setting are back after a disconnect, a pulled cable and a crash |

## Phase 2: Linux sender

Once the Mac version works, a Linux sender lets the Omarchy PC use the iMac as a screen too. The iMac app stays the same.

- **Capture:** a virtual screen in Hyprland, with its own list of changed areas.
- **Discovery and approval:** the same as on the Mac, including Allow once on the iMac.
- **One at a time:** the iMac shows one computer. A second one waits until the first disconnects.
- **Brightness:** a PC without a light sensor works like the mini. There is nothing to follow, but the PC’s brightness keys can send the same steps.

A plain USB-C cable from the PC’s USB 3.2 Gen 2x2 port to the iMac almost certainly won’t work. Direct USB links were only found for Apple silicon Macs, and the iMac is Intel. These two links should work:

| Link | Speed found | Catch |
| --- | --- | --- |
| **Thunderbolt card in the PC (preferred)** | About 17 Gbit/s reported between an M1 Mac and Linux | Needs a card that fits the Z690 Aorus Pro |
| 10-gigabit adapters: USB on the Gen 2x2 port, Thunderbolt on the iMac | 9 Gbit/s in one Linux test of the USB chip | Two adapters to buy, and the USB one needs its firmware set up by hand |

Buy neither until version 1 passes its step 2 test.

## Risks

- **Private Apple feature:** virtual displays use an undocumented API. It rules out the App Store, and a macOS update could break it.
- **Private brightness functions:** Apple offers no public way to set a built-in screen’s brightness or switch its automatic brightness. Lendlight uses the private ones that MonitorControl and Lunar use. If a macOS update removes them, only the brightness feature stops. The 2019 iMac gets no macOS after version 15, so its side should stay stable.
- **Brightness is unproven on your Macs:** the test must show that macOS reports changes made by the light sensor, that the iMac’s level can be set, and that the app can switch the iMac’s automatic brightness. I found no report of that switch on an Intel iMac.
- **Brightness keys at the lock screen:** macOS may not let the app see them there. Following would not be affected.
- **GPU may stay high:** drawing a 5K desktop costs the Mac something even without encoding. Step 2 measures this.
- **P3 color is unproven:** I haven’t confirmed that a virtual display can be given the iMac’s full P3 range. If it can’t, version 1 falls back to standard color.
- **Change list may be too broad:** if macOS reports larger areas than really changed, the app will compare tiles itself, at some CPU cost.
- **Permissions:** macOS needs Screen Recording and Local Network approval, plus Accessibility for the brightness keys. Sequoia may ask about Screen Recording again each month. Builds need a stable signing certificate, or the permission resets every time.
- **Protected video:** Netflix and similar services show as black, as in every app of this kind.

## Decisions made

1. Build a new app, named Lendlight, instead of extending OpenDisplay.
2. Add Linux as phase 2, and prepare the message format and connection for it now.
3. Release it free, in a public repository under GPL-3.0.
4. Let the brightness keys change the screen the pointer is on.
5. Offer following the MacBook’s automatic brightness as a setting that is off by default. While it follows, the app turns the iMac’s own off, with instructions as the fallback.

## Sources

- [DisplayBridge FAQ](https://displaybridge.app/faq): color modes, delay, login screen
- [Apple: SCStreamFrameInfo](https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo.md): list of changed areas
- [Apple forum: capturing the login window](https://developer.apple.com/forums/thread/814152)
- [Apple forum: permission lost after each build](https://developer.apple.com/forums/thread/819406)
- [AetherDesk lock screen tests](https://github.com/stormlantern-dev/aetherdesk/issues/3)
- [TidBITS: monthly Screen Recording prompt](https://tidbits.com/2024/08/19/apple-reduces-excessive-sequoia-permission-requests-shifts-to-monthly), written about the macOS 15 beta
- [OpenDisplay](https://github.com/peetzweg/opendisplay): source code read, including raw video change 444

* [Linux patch for direct USB-C links to Apple silicon Macs](https://ratatoskr.run/linux-usb/2026/04/3537173/t)
* [Linux support for the RTL8159 10-gigabit USB chip](https://ratatoskr.run/linux-usb/2026/05/3545670/t)
* [Apple: iMac 5K 2019 specifications](https://support.apple.com/en-ie/111998)
* [Gigabyte: Z690 Aorus Pro specifications](https://www.gigabyte.com/Motherboard/Z690-AORUS-PRO-rev-1x/sp)

- [KeepAwake: closed lid with a virtual display](https://keepawakeapp.com/guides/clamshell-mode-without-external-monitor.html), which says it works
- [Clamshell: closed lid without a monitor](https://clamshell.dev/guides/dummy-display-plug-vs-app-macbook-lid-closed), which says it isn’t enough
- [Apple: MacBook Pro 13-inch M1 specifications](https://support.apple.com/en-vn/111893)

* [MonitorControl](https://github.com/MonitorControl/MonitorControl): source code read, for reading and setting brightness and catching the keys
* [Lunar](https://github.com/alin23/Lunar): source code read, for switching automatic brightness and the closed lid
* [DisplayDeck](https://github.com/Roadmvn/DisplayDeck): source code read, for brightness change messages. I found no licence, so its code can’t be reused
* [macos-rdp-server](https://github.com/grio-co/macos-rdp-server): source code read, for putting the automatic setting back after a crash
* [Apple’s symbol lists](https://github.com/alexey-lysiuk/macos-sdk): the switch is in the Intel version of macOS 13.3, 14.5 and 15.5
* [TargetBridge](https://github.com/swellweb/targetBridge): source code read, for the jump to 100%
* [Apple forum: input stops when Accessibility is taken away](https://developer.apple.com/forums/thread/844416)
* [Apple: MacBook Pro 14-inch 2021 specifications](https://support.apple.com/en-mo/111902)
* [Apple: MacBook Pro 16-inch 2021 specifications](https://support.apple.com/111901)
* [Apple: Macs that run macOS Tahoe](https://support.apple.com/en-mz/122867), without the 2019 iMac
