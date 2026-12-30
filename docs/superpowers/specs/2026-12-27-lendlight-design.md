# Lendlight: design

Dec 27, 2026 · @Tuan Ha

Lendlight is a pair of small Mac apps that turn the 2019 iMac 5K into a screen for the M1 MacBook Pro or the M1 Mac mini over one Thunderbolt cable. Below, “the Mac” means whichever of those two is sending the picture. The picture skips video encoding, and the brightness keys work on the iMac too. With the picture off, the Mac’s keyboard and trackpad can control the iMac’s own desktop. The design was approved on December 27, 2026, and extended and reviewed on December 28. Everything you see of it is described in the [UI design](2026-12-28-lendlight-ui-design.md), which counts where the two differ.

## What matters most

1. **Sharp at 2560 × 1440:** macOS draws 5120 × 2880 pixels, and each one lands on exactly one pixel of the iMac, with no scaling anywhere. This is the default and the size both early tests use.
2. **Good for every day:** plug in the cable and the screen is there. It comes back by itself after sleep, a lock or a pulled cable, with no manual steps.
3. **2048 × 1152:** the second size, a little soft because the iMac enlarges it.

When two parts compete for time, the higher one wins. Everything else below stays in version 1, but is built after these.

## What version 1 does

- **Screen:** one extended 5K display that adds to the MacBook’s own screen, or is the mini’s only one (5120 × 2880, shown as 2560 × 1440 Retina) at up to 60 fps.
- **Sizes:** System Settings on the Mac offers the iMac’s own five sizes, from Larger Text to More Space, for the iMac alone. The four scaled ones stay in until Tuan has tested them on the iMac and decided which to keep.
- **Color:** full 8-bit color for normal desktop work. Heavy motion may drop to reduced color for a moment.
- **Discovery:** the iMac appears in the Mac’s menu by itself when the cable is plugged in.
- **Auto-connect:** after the first approval, the two reconnect without a click.
- **Lock screen:** visible on the iMac, so you can see what you type when unlocking.
- **Brightness keys:** they change whichever screen the pointer is on.
- **Unified brightness:** both screens can share one brightness, which the MacBook’s light sensor adapts. This setting is off by default.
- **Keyboard and trackpad:** with the cable in and the display disconnected, the Mac’s keyboard and trackpad control the iMac’s own desktop.

**Left out of version 1:** sound, copying text or files between the Macs, Wi-Fi, a Linux sender, 10-bit, HDR, more than one iMac, and the login screen after a restart.

**It has failed if** GPU use on the Mac is no better than DisplayBridge, the iMac’s brightness ever jumps to a level you didn’t choose, the trackpad feels worse on the iMac than on the MacBook, or connecting needs manual steps each day.

## Approaches

| Approach | Gain | Cost |
| --- | --- | --- |
| **New Swift apps (chosen)** | Full color, only the features you need, small enough to maintain | Most work; the capture and link code must be proven first |
| Build on OpenDisplay’s raw mode | Discovery and reconnecting already exist; 59 to 60 fps reported at 5K | Reduced color, a much larger app to work in, and the raw mode is an unmerged change that conflicts with the main code |
| Buy DisplayBridge | Works today, $29 once, 7-day trial | Standard color by default; its 10-bit mode runs at about 30 fps at 5K |

Lendlight is free and open source under GPL-3.0. That lets it reuse proven parts of OpenDisplay, such as the virtual display code, with credit. Anyone who distributes a changed version has to share their source too.

### Order of building

| Order | Gain | Cost |
| --- | --- | --- |
| **Screen first, input last (chosen)** | A screen for daily use as early as possible | Whether the trackpad can feel native is known only near the end |
| Screen first, with an early trackpad test | That risk is known sooner | The daily screen comes later |
| Input right after the picture works | Input is finished early | The daily screen waits longest, and input needs its connection anyway |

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
- **While motion goes on:** the picture stays in reduced color until the changes would fit in full color again. A cable that keeps up with reduced color is no reason to switch back.
- **When motion stops:** the whole picture is sent again in full color within about half a second.
- **Matching the iMac:** the Mac captures in Display P3 and labels frames that way. The iMac’s own color profile then handles the final step.

Reported speeds for Thunderbolt networking range from about 10 to 20 Gbit/s. Your own cable and Macs must be measured first.

## Display sizes

The iMac gets its own sizes in System Settings on the Mac, as if it were the iMac’s own screen. You open **Displays**, click **iMac**, and choose from a row between Larger Text and More Space. The MacBook’s size doesn’t change.

These are the five sizes of a 27-inch iMac 5K:

| Size | macOS draws | Sent over the cable | On the iMac |
| --- | --- | --- | --- |
| 1600 × 900 (Larger Text) | 3200 × 1800, 0.4 times the default’s work | As drawn | Enlarged 1.6 times, the softest |
| 2048 × 1152 | 4096 × 2304, 0.6 times | As drawn | Enlarged 1.25 times, a little soft |
| **2560 × 1440 (Default)** | 5120 × 2880 | As drawn | Every pixel exact |
| 2880 × 1620 | 5760 × 3240, 1.3 times | Shrunk to 5120 × 2880 | A little soft |
| 3200 × 1800 (More Space) | 6400 × 3600, 1.6 times | Shrunk to 5120 × 2880 | A little soft |

- **Who scales:** for the two smaller sizes, the iMac’s GPU enlarges the picture, so the Mac and the cable do less than at the default. For the two larger ones, macOS shrinks it while capturing. The cable carries no more than at the default, but the Mac draws more.
- **Changing the size:** the old picture stays until the new one is complete, within about a second. Nothing reconnects.
- **Remembered:** the app keeps your choice for this iMac and puts it back after a reconnect or a restart. At any other time, what you pick in System Settings counts.
- **Other sizes:** macOS can list more of them under its option to show all resolutions. They work, with black bars if the shape differs, but aren’t remembered.
- **The iMac’s own desktop:** its size is a separate setting on the iMac. Leave it at Default, or the picture is scaled a second time.

### What can’t match a built-in screen

- **Listed as a separate screen:** it appears as “iMac”, not as “Built-in Display”. I found no way for an app to mark a virtual screen as built in.
- **Not Apple’s identity:** the app doesn’t give the screen an Apple display’s identity numbers. That would claim to be Apple hardware, and macOS could apply settings meant for the real one. I found nothing that needs it.
- **More Space on a basic M1:** BetterDisplay’s guide from 2023 gives a limit of 6144 pixels across for virtual screens on basic M1 and M2 chips. More Space needs 6400. If macOS refuses it, the largest size becomes 3008 × 1692, which fits. The M1 Pro and M1 Max have a higher limit.

### How sure this is

SideScreen, another open-source app, does this for Android screens. Its author found that macOS builds the row from the Retina sizes a screen lists, and that one size alone gives no row. After listing five, they switched seven times in System Settings during a session on macOS 26, with no reconnect. I found no report for a 5K screen or an M1, and no picture of the row.

Tuan ran `scripts/display-sizes-test.sh` on the M1 Pro MacBook with macOS 27 on December 28 and counts it as passed: 2560 × 1440 and 2048 × 1152 are both there. The screenshot shows a row of four pictures for the iMac, not five, so one size may appear only in the full list. The script’s own output wasn’t saved. How each scaled size looks on the iMac is still untested.

If a scaled size turns out badly in Tuan’s test on the iMac, it is taken off the list. That never holds up 2560 × 1440.

## Discovery and connecting

1. The iMac app starts at login and announces itself with Bonjour, on direct cable connections only and never on Wi-Fi. Wi-Fi is left out by its type, because a Wi-Fi link without a router address would otherwise look like a direct cable.
2. The Mac’s menu bar app lists it by name, for example “iMac 5K, ready”.
3. The first time, you click the iMac’s name on the Mac, then click **Allow** once on the iMac.
4. Both Macs save each other’s key. The same first exchange also sets up the encryption that the keyboard and trackpad use later. From then on, plugging in the cable or waking the Macs connects them.

The iMac asks only after a click on the Mac. After **Don’t Allow** or **Forget…**, the Mac waits for your next click on **Connect display** and doesn’t ask by itself.

| Situation | What happens |
| --- | --- |
| Cable unplugged | The iMac returns to its own desktop. The Mac keeps the virtual screen for 10 seconds, then moves its windows to its other screen. With no other screen, as on a mini, it keeps the virtual one |
| Connection lost | Noticed within 3 seconds, then retried until it works |
| You click **Disconnect display** | The picture stays off until you click **Connect display**. The keyboard and trackpad stay shared, unless you turned that off. A Mac with no other screen stays connected in any case, so that the iMac can bring the picture back |
| No direct cable connection found | The menu says so and points to network settings |
| Unknown computer connects | Refused until you click Allow on the iMac |

## Brightness

The brightness keys always work on the iMac. One brightness for both screens is a setting that starts off.

### Brightness keys

When you press a brightness key with the pointer on the iMac, the Mac’s app catches it and sends it over the cable, so the MacBook doesn’t change. The iMac moves to the next of 16 steps, also from a level in between, and shows an indicator. With Shift and Option held, it moves by a quarter step. With the pointer on the MacBook, the keys change the MacBook. With unified brightness on, they change both screens, wherever the pointer is.

This also works while you control the iMac with the picture off.

The keys need the Accessibility permission for Lendlight on the Mac. Without it, they keep changing the MacBook.

### Unified brightness

“Unify brightness” is a switch in the main window of the Mac’s app, because the iMac’s own menu is hidden behind the picture. While it is on, both screens have the same level. The MacBook’s level is the shared one, and the iMac follows it. Tuan chose this on December 29, 2026. Before, the iMac only followed, and a key press on it became a lasting difference.

1. When you turn it on, the iMac’s app notes the iMac’s level and automatic setting on disk. Then it turns the iMac’s own automatic brightness off, because two light sensors would pull against each other.
2. It checks that the change worked. The iMac then eases to the MacBook’s level over about a second, and does so again each time the MacBook’s level changes.
3. When following ends, the iMac gets its earlier automatic setting back.

If the app can’t turn it off, a sheet on the main window shows how to turn off “Automatically adjust brightness” by hand. It opens by itself only right after you turn the switch on. If the problem comes up later, the window and the menu say so, and a button there opens the sheet. The sheet’s button **Show the iMac’s display settings** hides the picture and opens that page on the iMac. Following starts by itself once the setting is off.

A brightness key press with the pointer on the iMac moves both screens by the same step. If you change the level on the iMac itself, its app tells the Mac, and the MacBook gets that level too. There is no difference to set between the two.

| Situation | What happens |
| --- | --- |
| The setting is off | The iMac’s automatic brightness stays as you have it. Only you or macOS changes the iMac’s level |
| The app can’t turn the iMac’s automatic brightness off | The window and menu say so, the instructions open if you have just turned the switch on, and the iMac doesn’t follow yet. The keys still work |
| You turn the iMac’s automatic brightness on yourself while following | Following pauses, and the window and menu say so. The app doesn’t turn it off again until you click **Unify Again** |
| Following, and the room gets darker or brighter | Both screens change |
| Following, and you press a key with the pointer on the MacBook | Both screens change, the iMac within a moment |
| Following, and you press a key with the pointer on the iMac | Both screens change, and only the iMac shows the indicator |
| Following, and you change the level on the iMac itself | The MacBook gets it within about a second |
| Following, and you drag the MacBook’s brightness slider | The iMac follows, because macOS doesn’t tell the app whether you or the light sensor moved it |
| MacBook with its lid closed | The iMac gets its automatic setting back until the lid opens, and the keys still work |
| Mac mini | The setting is greyed out, because there is no second screen. The keys still work |
| You disconnect the display, or the cable is out for 10 seconds | After following, the iMac gets back the level and automatic setting it had before. Otherwise it keeps the level you chose |
| The iMac app crashes | It opens again by itself and does the same |

- **The iMac’s automatic setting:** the app changes it only while the iMac follows the MacBook. With following off, or with the mini, it never touches it.
- **The MacBook’s level:** the app sets it only while the iMac follows, and only after you changed the iMac. It never touches the MacBook’s automatic setting.
- **No fixed level:** the apps never send a level that you or macOS didn’t choose, except [while the Mac’s screen sleeps](2026-12-30-keep-unlocked-design.md). TargetBridge starts at 100% and sends that on each connection, so the iMac jumps to full brightness. That was read in TargetBridge’s source code. DisplayBridge, which Tuan uses, isn’t open source, so whether it does the same is unknown.
- **Same level, same look:** Apple rates the iMac and every M1 MacBook Pro at 500 nits, so both use the same slider position. If they don’t look alike, you can’t correct it while they are unified.
- **Never black:** Lendlight keeps the iMac at least one step above its lowest level, and never sets the MacBook lower than that.
- **On the MacBook:** “Automatically adjust brightness” has to be on there, or there are no automatic changes to follow.

## Keyboard and trackpad

With the cable in and the display disconnected, the iMac shows its own desktop, and the MacBook’s keyboard and trackpad can control it. This is ready by itself after **Disconnect display**. A switch in the main window of the Mac’s app, **Share keyboard and trackpad**, turns it off.

### Moving between the two

- **By the pointer:** push it through the screen edge where the iMac’s picture was. It appears on the iMac, and comes back through the opposite edge.
- **By the keyboard:** Control-Option-Command-K switches either way. The Mac handles this one itself, so it works even if the iMac doesn’t answer. The iMac’s pointer starts where it last was.
- **While you control the iMac:** the MacBook gets no key, click or movement. Its pointer is hidden, also if macOS shows it again meanwhile, and a small panel says what you’re controlling.
- **The first time:** the iMac asks “Let ‘MacBook’ control this iMac with its keyboard and trackpad?” This is separate from the display approval, because it allows typing in every app there. The iMac also needs its own Accessibility permission for this, given once with its own keyboard and mouse.

### As smooth as on the MacBook

The MacBook sends what its own trackpad has already produced: each movement after acceleration, and each scroll step, including the run-out after you lift your fingers. The iMac plays each one at the moment it arrives. So your speed setting applies once, and scrolling slows down the same way.

The other way is to send raw finger touches to an imitation trackpad on the iMac. In theory every gesture would then be native. In practice Apple has to grant permission for such a device, and in one published test macOS ignored its touches even with the checks off. Only a kernel extension is known to work, and that means lowering the iMac’s security. It would also work out speed and run-out a second time.

| Trackpad action | On the iMac |
| --- | --- |
| Moving, tapping, clicking, dragging, two-finger click | Has to feel the same, or the feature isn’t finished |
| Scrolling, its run-out and bounce, two-finger swipe between pages | Has to feel the same, or the feature isn’t finished |
| Pinch, rotate, double-tap to zoom | Follows your fingers, with private Apple events. Tested on December 29, 2026 |
| Swiping between spaces, Mission Control, show desktop | Follows your fingers, with private Apple events. Tested on December 29, 2026 |
| Notification Center swipe, three-finger look-up | Unknown until tested |
| Force click, and apps that read single fingers | Not carried over |

Two things stay different whatever the app does:

- **Refresh:** the iMac draws 60 times a second. That equals a 13-inch M1 MacBook Pro, but the 14- and 16-inch ones reach 120, so their own screens can look smoother.
- **Distance:** the same finger movement covers the same number of points on both. Points are about a sixth larger on the iMac, so the pointer travels a little further there.

### Keyboard

- **Shortcuts:** Command-Tab, Command-Space, Mission Control, volume and media keys go to the iMac.
- **Languages:** the MacBook sends keys, not letters, and the iMac’s own input source turns them into text. For Vietnamese, turn on the same typing method on the iMac. If you use an app such as EVKey or OpenKey, it has to run there too.
- **Passwords:** a password field on the iMac should work. If one is active on the MacBook, macOS hides the keys from every other app. Lendlight then brings its panel to the front, which ends that. If it doesn’t, the panel names the problem.
- **Lock screen:** expected to work on the iMac’s lock screen. It can’t work after an iMac restart until someone logs in there.
- **Stays on the MacBook:** the power button and Touch ID. Caps Lock and the Globe key need a test.

### If something goes wrong

| Situation | What happens |
| --- | --- |
| Cable pulled, or the iMac app hangs or crashes | Control returns to the MacBook within half a second |
| Connection lost with a key or button held | The iMac releases it within half a second |
| The iMac app crashes with a key held | It is released when the app opens again by itself, within about 15 seconds |
| You switch with a key held | A key is released on the Mac where it was pressed, so none stays stuck |
| Lendlight hangs on the MacBook | macOS turns off its hold on the keyboard and trackpad. Lendlight doesn’t take them back by itself |
| The iMac’s screen is asleep | Switching to it wakes it |
| You use the iMac’s own mouse at the same time | It works too. The pointer goes on from where that mouse left it |
| You connect the display again | Sharing stops, because the pointer then reaches the iMac as a normal second screen |
| MacBook with its lid closed and no other screen | The MacBook sleeps, so nothing is shared |
| Mac mini | Its own keyboard and mouse or trackpad work the same way. With no other screen, it starts controlling the iMac as soon as the display is disconnected |

You can also turn the picture back on from Lendlight’s menu on the iMac.

- **Who may type:** only a Mac you approved for this, over the cable. The iMac’s menu can stop it at any time.
- **Encrypted:** keys and movements are encrypted on the cable, because they include passwords. The picture isn’t, for speed.
- **Delay:** the picture is off while you control the iMac, so nothing else fills the cable. One published test of a similar cable link took 0.3 ms for a message and its answer.

### Compared with Universal Control

Apple’s Universal Control already lets one keyboard and trackpad control both of these Macs. It is free, and it also copies text and files. It needs macOS 12.4, the same Apple Account, and Wi-Fi, Bluetooth and Handoff on both. If that suits you and feels smooth, you don’t need Lendlight’s version.

Lendlight’s adds the cable, so it doesn’t depend on Wi-Fi, Bluetooth or an Apple Account, and its delay can be measured. I found no published delay figures for Universal Control, so the plan compares the two side by side. Use only one at a time, because both watch the same screen edge.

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
| Sender | MacBook Pro or Mac mini, macOS 14 or later | Small menu and a main window, virtual display and its sizes, capture, change tiles, connection, reading brightness, catching keys and trackpad movements |
| Receiver | iMac, macOS 13 or later | Small menu and a main window, announces itself, approves the Mac, draws the full-screen picture, sets the iMac’s brightness, plays keys and movements |
| Shared code | Both | Message format, tile packing, approval keys, and the rules for reconnecting, brightness, input and display sizes |
| Link test | Both | Command-line tool for speed and delay, kept for troubleshooting |

Version 1 is all Swift, in one Xcode project, using Apple’s frameworks only. The message format is written down separately and holds nothing Mac-only, so a Linux sender can use the same iMac app later.

## Order of work

1. **Link test:** measure speed and delay both ways over your cable. Below 8 Gbit/s, stop and rethink. At 11 or more, full-screen motion at 5K and 60 fps is a promise. In between, go on, but expect about 40 to 55 fps when the whole screen changes. One connection decides this. Four at once are measured too, to see whether several would help.
2. **Bare picture:** virtual display at 2560 × 1440, whole frames, simple window on the iMac. Compare the Mac’s GPU use with DisplayBridge doing the same work. If it isn’t clearly lower, stop here.
3. **Changed areas in full color:** tiles, LZ4, and the switch to reduced color for heavy motion.
4. **Daily use:** discovery, approval, auto-connect, lock, sleep and the menu bar app. After this step, Tuan uses it as the normal screen at 2560 × 1440, and anything that gets in the way is fixed before going on.
5. **Display sizes:** following a size picked in System Settings, and scaling the picture. 2048 × 1152 comes first. Tuan then tests each scaled size and decides which stay.
6. **Brightness:** the keys, then following the MacBook. It starts with a short test on the real Macs, because it relies on private Apple functions.
7. **Keyboard and trackpad:** first a test of movement and scrolling on both Macs, then switching between them, then the gestures.

Steps 1 and 2 are the real test of the idea, and they come before any polish.

## How we’ll know it works

These targets are proposals to adjust after step 2. Version 1 is ready only when both the MacBook Pro and the Mac mini pass them.

| Check | Target |
| --- | --- |
| Sharpness at 2560 × 1440 | Each pixel macOS draws lands on exactly one pixel of the iMac, with no scaling |
| Still picture | Every pixel received equals the pixel captured. At the two larger sizes, that is after macOS has shrunk it |
| Normal desktop work | 55 fps or more while scrolling a full-screen page |
| Full-screen motion | 55 fps or more at 5K in reduced color, if the link reaches 11 Gbit/s |
| Delay added | Under 30 ms |
| Mac’s GPU use | Power and active time both clearly below DisplayBridge in the same test, at the default size |
| Reconnect after cable or wake | Under 5 seconds, 20 times in a row |
| Long run | 8 hours with no growing memory use or delay |
| Brightness following, when on | The iMac settles within 2 seconds of a change on the MacBook, with no visible jump or flicker |
| Brightness keys | The iMac reacts within 0.2 seconds. The MacBook’s brightness moves only with unified brightness on |
| Brightness afterwards | After following, the earlier level and automatic setting are back after a disconnect, a pulled cable and a crash |
| Trackpad, nothing lost | Every movement and scroll step on the MacBook is played on the iMac once, in order, over the same distance |
| Trackpad delay | A message and its answer take under 3 ms typically, and under 8 ms in 99 of 100 cases |
| Trackpad evenness | In 99 of 100 cases, the time between two movements differs by less than 2 ms from the MacBook’s |
| Trackpad on screen | During a steady movement, the iMac skips no more refreshes than the MacBook does at 60 Hz |
| Trackpad by feel | You make the same ten movements on both Macs and notice no difference beyond the two named above |
| Getting control back | Within half a second of a pulled cable or a crash, 20 times in a row. No key stays stuck on either Mac |
| Display sizes in System Settings | 2560 × 1440 and 2048 × 1152 can be chosen there, and the MacBook’s size never moves. The other three are offered until Tuan’s test decides |
| Changing the size | The new picture is complete within 1 second, with no reconnect and no black screen, 20 times in a row |
| Speed at other sizes | Of the sizes that stay, the two smaller ones meet the default’s targets. For the two larger ones 55 fps is the goal, and the README gives what was measured |

## Phase 2: Linux sender

Once the Mac version works, a Linux sender lets the Omarchy PC use the iMac as a screen too. The iMac app stays the same.

- **Capture:** a virtual screen in Hyprland, with its own list of changed areas.
- **Discovery and approval:** the same as on the Mac, including Allow once on the iMac.
- **One at a time:** the iMac works with one computer. A second one waits until the first has disconnected the display and stopped sharing its keyboard.
- **Brightness:** a PC without a light sensor works like the mini. There is nothing to follow, but the PC’s brightness keys can send the same steps.
- **Keyboard and mouse:** the messages hold nothing Mac-only, so a Linux sender can share these later too.

A plain USB-C cable from the PC’s USB 3.2 Gen 2x2 port to the iMac almost certainly won’t work. Direct USB links were only found for Apple silicon Macs, and the iMac is Intel. These two links should work:

| Link | Speed found | Catch |
| --- | --- | --- |
| **Thunderbolt card in the PC (preferred)** | About 17 Gbit/s reported between an M1 Mac and Linux | Needs a card that fits the Z690 Aorus Pro |
| 10-gigabit adapters: USB on the Gen 2x2 port, Thunderbolt on the iMac | 9 Gbit/s in one Linux test of the USB chip | Two adapters to buy, and the USB one needs its firmware set up by hand |

Buy neither until version 1 passes its step 2 test.

## Risks

- **Private Apple feature:** virtual displays use an undocumented API. It rules out the App Store, and a macOS update could break it.
- **Private brightness functions:** Apple offers no public way to set a built-in screen’s brightness or switch its automatic brightness. Lendlight uses the private ones that MonitorControl and Lunar use. If a macOS update removes them, only the brightness feature stops. The 2019 iMac gets no macOS after version 15, so its side should stay stable.
- **Brightness is unproven on your Macs:** the test must show that macOS reports changes made by the light sensor, that the iMac’s level can be set, and that the app can switch the iMac’s automatic brightness. The switch itself passed on December 28 on Tuan’s iMac with macOS 15.8.3: with it off, the brightness stayed the same while the sensor was covered. Whether macOS adapts normally again over the following minutes is still to be checked.
- **Brightness keys at the lock screen:** macOS may not let the app see them there. Following would not be affected.
- **GPU may stay high:** drawing a 5K desktop costs the Mac something even without encoding. Step 2 measures this.
- **P3 color is unproven:** I haven’t confirmed that a virtual display can be given the iMac’s full P3 range. If it can’t, version 1 falls back to standard color.
- **Change list may be too broad:** if macOS reports larger areas than really changed, the app will compare tiles itself, at some CPU cost.
- **Permissions:** macOS needs Screen Recording and Local Network approval, plus Accessibility for the brightness keys. Sharing the keyboard and trackpad uses the same Accessibility permission, and adds one on the iMac. From macOS 27.3, Apple calls it System & App Protection Override and shows much stronger warnings before you can allow it. The iMac stays on macOS 15, so only the sending Mac is affected. Sequoia may ask about Screen Recording again each month. Builds need a stable signing certificate, or the permission resets every time.
- **Trackpad smoothness is unproven:** the method is sound on paper, and other apps use parts of it. Nobody has published measurements on these Macs. If slow movements turn out to arrive only in whole points, precise pointing would feel coarser, and that has to be solved first.
- **Private gesture events:** pinch and swipes between spaces rely on undocumented Apple events, and macOS 26 and 27 both changed them. A macOS update on the MacBook could break them again. Moving, clicking and scrolling don’t depend on them.
- **Display sizes are only partly proven:** they can be chosen on the MacBook, but no picture has reached the iMac yet, the mini is untested, and which size macOS marks as Default wasn’t noted. Another developer reports that a virtual screen can’t be removed after its size was changed, until the app that made it quits. OpenDisplay changes sizes too, so the plan checks this.
- **Larger sizes cost the Mac more:** More Space makes macOS draw 1.6 times as many pixels. On a basic M1 that may miss 55 fps, or use as much GPU as DisplayBridge does at the default.
- **Protected video:** Netflix and similar services show as black, as in every app of this kind.

## Decisions made

1. Build a new app, named Lendlight, instead of extending OpenDisplay.
2. Add Linux as phase 2, and prepare the message format and connection for it now.
3. Release it free under GPL-3.0. The repository stays private until Tuan makes it public.
4. Let the brightness keys change the screen the pointer is on.
5. Offer one brightness for both screens as a setting that is off by default. While it is on, the app turns the iMac’s own off, with instructions as the fallback.
6. Share the keyboard and trackpad while the display is disconnected, gestures included. Smoothness equal to the MacBook’s is a condition for finishing it.
7. Offer the iMac’s five sizes in macOS’s own System Settings, for the iMac alone. A size menu in Lendlight is only a fallback.
8. Put native 2560 × 1440 and daily use before everything else, with 2048 × 1152 second. Build in that order, input last.
9. Keep all scaled sizes until Tuan has tested them on the iMac.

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

- [Apple: Universal Control](https://support.apple.com/en-asia/102459): Macs, macOS versions and settings it needs
- [Inside Universal Control](https://eclecticlight.co/2022/06/06/inside-universal-control/): the iMac’s own keyboard layout decides the letters there too
- [vhid: a virtual trackpad](https://github.com/promptctl/vhid/blob/master/docs/design/trackpad.md): permission refused, and no touches with the checks off
- [teleport](https://github.com/johndbritton/teleport): source code read, for the same method between Macs. Its licence is GPL-2.0, so its code isn’t copied
- [lan-mouse’s input capture](https://docs.rs/crate/input-capture/0.4.0/source/src/macos.rs): source code read through a summary. GPL-3.0, so it can be reused with credit
- [GlassPad](https://github.com/ok123zxx/GlassPad): pinch, scrolling and swipes between spaces from an ordinary app. MIT licence
- [iss](https://github.com/joshuarli/iss/blob/master/iss.c): what macOS 26 and 27 changed in swipe events
- [rikka: trackpad gestures](https://github.com/tsukiyolab/rikka/pull/76): an app that catches them on the controlling Mac
- [Thunderbolt delay test](https://personal-website-production.pages.dev/blog/thunderbolt-networking-is-underused): a MacBook Air and a Linux laptop
- [TidBITS: macOS 27.3 permissions](https://tidbits.com/2026/12/08/macos-27-3-makes-powerful-app-permissions-scarier-and-more-confusing/)
- [Apple forum: catching keys in macOS 27.3](https://developer.apple.com/forums/thread/860768), one developer’s test
- [Many Tricks: apps that need approval in macOS 27.3](https://manytricks.com/blog/?p=6769)
- [Symless: passwords block shared keyboards](https://support.symless.com/hc/en-us/articles/35742455628945-Keyboard-not-working-on-macOS-client-but-mouse-works)
- [Symless forum: sharing works on a locked Mac, not before login](https://forums.symless.com/topic/6140-doesnt-work-when-os-x-as-guest-is-locked/)
- [Apple: trackpad gestures](https://support.apple.com/102482)
- [MacBook Pro screens](https://en.wikipedia.org/wiki/MacBook_Pro_%28Apple_silicon%29): refresh rates and pixel density

- [EveryMac: sizes of the Retina 5K iMac](https://everymac.com/systems/apple/imac/imac-aluminum-tapered-edge-faq/how-to-run-imac-retina-5k-at-full-resolution.html), the five sizes
- [SideScreen change 63](https://github.com/tranvuongquocdat/SideScreen/pull/63): sizes listed for a virtual screen, and switching between them in System Settings
- [OpenDisplay issue 542](https://github.com/peetzweg/opendisplay/issues/542): why it puts its own size back every 2 seconds, which Lendlight must not copy
- [BetterDisplay guide, 2023](https://github.com/waydabber/BetterDisplay/wiki/Fully-scalable-HiDPI-desktop/50692efe336ee1ef20a2f440e11610417f8db22d): the limit on basic M1 and M2 chips
- [go-macos/virtualdisplay](https://pkg.go.dev/github.com/go-macos/virtualdisplay): how macOS remembers sizes, and the report on removing a virtual screen
- [iDroid change 2180](https://github.com/tiann/iDroid/pull/2180): how macOS picks a default size from the screen’s width in millimetres
- [Chromium’s list of the private virtual display functions](https://chromium.googlesource.com/chromium/src/+/d441ddf663e568fe8383d59a31e0dfacb9d9535b/ui/display/mac/test/virtual_display_mac_util.mm), with nothing for a built-in screen
- [WebRTC’s capture code](https://webrtc.googlesource.com/src//+/ab009c27b4ff22b15f81a2de730f3075bf676cfd/modules/desktop_capture/mac/screen_capturer_sck.mm): following a changed screen size
- [Apple: ScreenCaptureKit talk](https://developer.apple.com/videos/play/wwdc2022/10155/): scaling, and changing a running capture
