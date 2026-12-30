<p align="center">
  <img src="design/icon/Lendlight-icon.svg" width="160" alt="Lendlight icon">
</p>

<h1 align="center">Lendlight</h1>

<p align="center">Use an iMac 5K as a sharp display for another Mac, over one Thunderbolt cable.</p>

Lendlight is two small apps. **Lendlight** runs on the Mac that sends the picture. **Lendlight Display** runs on the iMac. Both live in the menu bar.

- **Sharp:** 2560 × 1440 by default, with every pixel shown on exactly one pixel of the iMac. The picture is sent without video encoding.
- **Quick:** about 58 frames a second in full-screen motion, with a median delay of about 20 ms.
- **Connects by itself:** plug in the cable and the picture appears, once you have allowed the Mac on the iMac.
- **Brightness keys work on the iMac.** If you like, both screens share one brightness.
- **Keyboard and trackpad:** when the picture is off, the Mac can control the iMac, with gestures.
- **Updates itself:** both apps install new versions from GitHub at a quiet moment.

This is early software. Its author uses it on one pair of Macs: a MacBook Pro (M1 Pro) with macOS 27 and an iMac 5K (2019, Intel) with macOS 15.8.3. Other Macs and macOS versions are untried.

## What you need

- A Mac with Apple silicon and macOS 14 or later
- An iMac 5K with macOS 13 or later
- A Thunderbolt cable between them
- To build: Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and your own Apple Development certificate

## Install

Download both apps from [Releases](https://github.com/tuanht/lendlight/releases). The notes there say how to open them, because macOS blocks them at first.

From version 0.10.0 on, both apps update themselves, see [Updates](#updates). To move there from 0.9.0, install both by hand once. macOS then asks for the permissions again, and perhaps one last time for the password of your login keychain. Allow it, so that the two Macs stay connected to each other.

Or build both apps yourself on the sending Mac. They are called **Lendlight Debug** and **Lendlight Display Debug**, and macOS treats them as other apps than the ones from Releases. So they need their own permissions, and the two Macs have to be connected once more. Quit the other two apps first, because only one of each can run. [Development](docs/development.md) has more on building.

1. On the iMac, turn on **Remote Login** in **System Settings > General > Sharing**.
2. In the project folder, copy `.env.example` to `.env`. Fill in your Apple Development team ID as `DEVELOPMENT_TEAM`, and the iMac's `user@host` as `IMAC_HOST`.
3. Install the iMac's app. This copies Lendlight Display Debug to `~/Applications` on the iMac:

   ```sh
   brew install xcodegen
   scripts/deploy-receiver.sh
   ```

4. Build the Mac's app and open it:

   ```sh
   xcodebuild -scheme Sender -configuration Debug -destination 'generic/platform=macOS' \
       -derivedDataPath build build
   open "build/Build/Products/Debug/Lendlight Debug.app"
   ```

Keep signing with the same certificate. Otherwise macOS asks for the permissions again.

To update your own build, quit both apps and run the same steps. Update the iMac first. An own build never updates itself.

## Updates

Both apps from Releases look for a new version on GitHub once a day, download it and install it at a quiet moment. The permissions stay.

- **A quiet moment** is a minute without a picture, without control of the iMac and with the app's window closed. The iMac's app also waits while it keeps the iMac unlocked for a connected Mac. Quitting the app installs the update too.
- **Update Now** in the app's window doesn't wait. The picture goes away for a moment and comes back.
- After a week without a quiet moment, the menu offers the update as well.
- To decide yourself, turn off **Update automatically** in each app's window, and click **Check for Updates…** there.
- The iMac needs internet for its own updates. The two apps can have different versions, also in the same release.
- If the window says that this copy can't update itself, move the app to a folder that you may change, such as Applications, and open it from there.
- After an update, macOS doesn't open Lendlight Display again if it crashes, until your next login on the iMac. For about a minute after an update, macOS may also say that Lendlight Display was added to the login items.

An update has to be signed with the author's key, or it isn't installed. GitHub sees your IP address, as with any download. Nothing else is sent.

## First connection

1. Connect the Thunderbolt cable.
2. Open **Lendlight Display** on the iMac, then **Lendlight** on the Mac.
3. On the Mac, click **Connect display**.
4. On the iMac, click **Allow**.
5. Allow the permissions that macOS asks for.

After that, the two connect by themselves over the cable. They never use Wi-Fi. **Open at login** is turned on in both apps with the first approval. After a login, only the icon in the menu bar shows. To open the window, use the menu of that icon, or open the app again, for example in the Dock.

With **Open at login** on, macOS opens Lendlight Display again if it crashes, but only from your next login on the iMac. Until then, open it by hand after a crash.

After **Disconnect display**, the picture stays off. Plugging in the cable or restarting doesn't bring it back. To get it back, click **Connect display** on the Mac. If keyboard and trackpad sharing is on, or the Mac has no other screen, the two stay connected. Then you can also do it on the iMac: choose **Show** (your Mac's name)**'s screen** in the menu, or click **Show its screen** in Lendlight Display's window.

If the Mac says there is no cable connection, check **Thunderbolt Bridge** in **System Settings > Network**.

## Permissions

| Mac | Setting in **Privacy & Security** | Needed for |
|---|---|---|
| Both | **Local Network** | Finding each other |
| Sending Mac | **Screen & System Audio Recording** | The picture. Lendlight calls it Screen Recording |
| Sending Mac | **Accessibility** | The brightness keys, and sharing the keyboard and trackpad |
| iMac | **Accessibility** | Sharing the keyboard and trackpad only |

- macOS may ask about Screen Recording again about once a month.
- From macOS 27.3, Apple lists Accessibility under **System & App Protection Override** and warns much more strongly. Choose Lendlight there, then **Bypass System Protections**. That lets an app see and change what you type and click. Lendlight uses it only for the brightness keys and for controlling the iMac. This has not been tried, because the author's MacBook is on an earlier version.

## Display sizes

On the Mac, open **System Settings > Displays** and click **iMac**. Five sizes are offered: 1600 × 900, 2048 × 1152, 2560 × 1440 (the normal one), 2880 × 1620 and 3200 × 1800. Lendlight remembers your choice for this iMac.

On the iMac itself, leave the display at **Default**. Otherwise the picture is scaled twice.

2048 × 1152 looks about 98% as sharp as the iMac's own setting, by eye. In full motion the picture has less color detail for a moment. It returns to full color when the motion stops.

Speed was measured at 2560 × 1440 only. A full-screen clip kept the MacBook's GPU about half busy, and extra battery use is not measured. Keep a MacBook on its charger.

## Performance

While the iMac is connected, Lendlight's window shows:

- **Cable speed:** measured once at each connection, for about 0.3 seconds before the picture starts. About 22 Gbit/s is normal on the author's Macs. If it is much lower, quit Lendlight Display on the iMac and open it again.
- **Picture delay, Frame rate and Data sent:** updated every second while the picture is on. With little motion, a low frame rate is normal, because only changes are sent.

## Leaving the picture on the iMac

Move the iMac's own mouse quickly, or press Escape on its keyboard. A bar appears with **Disconnect display**. Control-Option-Command-D does the same while the picture is in front.

## Brightness

- **Keys:** with the pointer on the iMac, the brightness keys change the iMac. With the pointer on the MacBook, they change the MacBook. Shift and Option give quarter steps.
- **Unify brightness:** a switch in Lendlight's window, off by default. While it is on, both screens give about the same light, and the keys change both, wherever the pointer is. The iMac's slider is usually lower than the MacBook's then, because the iMac is brighter at the same position. When the MacBook is at about 30% or less, the iMac stays at its lowest level. The MacBook's light sensor adapts both. While it is on, the iMac's automatic brightness is switched off, and put back afterwards. If that fails, Lendlight shows how to do it by hand. System Settings on the iMac can show an old value while it is open. Close and open it again to see the real one.
- **MacBook:** both work. "Automatically adjust brightness" has to be on there, or neither screen adapts to the room. With the lid closed, the keys change only the iMac.
- **Mac mini:** only the keys. It has no screen of its own.

Lendlight uses private Apple functions for this. A macOS update can stop it.

## Keyboard and trackpad

It is off by default.

First, turn off Universal Control, because both watch the screen edge. On each Mac, open **System Settings > Displays > Advanced** and turn off "Allow your pointer and keyboard to move between any nearby Mac or iPad".

1. On the Mac, turn on **Share keyboard and trackpad** in Lendlight's window.
2. On the Mac, allow Lendlight under **Accessibility**.
3. Click **Disconnect display**.
4. On the iMac, click **Allow**, and allow Lendlight Display under **Accessibility**. This is a second question, separate from the display one.

- **To the iMac:** push the pointer through the edge where the iMac's picture was, choose **Control iMac** in the menu, or press Control-Option-Command-K. With the menu or the keys, the pointer starts where it last was on the iMac.
- **Back:** push through the opposite edge, or press Control-Option-Command-K. You can also pull the cable.
- **Mac mini with no other screen:** there is no edge to push through. Control-Option-Command-K connects the display again.
- **Stop it from the iMac:** while the Mac controls it, the iMac's menu has **Stop** (your Mac's name) **controlling this iMac**. At any time, you can turn off **Allow it to control this iMac** in Lendlight Display's window.

An allowed Mac can type and click in every app on the iMac. Keys and movements are encrypted on the cable. The picture is not.

**Typing method:** the iMac's own input source turns keys into text. For Vietnamese, for example, turn on the same typing method on the iMac, under **System Settings > Keyboard > Text Input**. An app such as EVKey or OpenKey has to run there too. This has not been tried yet.

**Gestures:** moving, clicking, dragging and scrolling are carried to the iMac. So are pinch, rotate, double-tap to zoom, swiping between desktops, Mission Control, and showing the desktop with thumb and three fingers. Force click is not carried over. The power button and Touch ID stay on the Mac.

## Lock screen, login and lid

- **Lock screen:** it is meant to show on the iMac. This has not been checked.
- **When the Mac's screen sleeps,** the iMac's goes to sleep too, and macOS may then lock the iMac. To avoid that, turn on **Keep this iMac unlocked while a Mac is connected** in Lendlight Display's window. The iMac then turns black and as dark as possible instead, and comes back with the Mac. Anyone at the iMac can use it meanwhile, even while the Mac is locked. When the connection ends, macOS can lock the iMac as usual.
- **Login screen after a restart:** it does not show on the iMac. On a MacBook, log in on its own screen. On a mini, type your password without seeing it, or plug in a monitor. FileVault's unlock screen is the same. The iMac has to be logged in too.
- **MacBook with the lid closed:** not tested and not promised. Use it with the lid open.

## Other limits

- Protected video, such as from streaming services, is expected to show black.
- No sound, no copying of files or text between the Macs, no HDR, and one iMac at a time.
- The Mac mini has not been tried as the sending Mac.
- Taking the Accessibility permission away while Lendlight runs has not been tried. End the control of the iMac first.
- Color has not been compared with the iMac's own.
- Long runs of many hours have not been tested.
- The virtual display uses an Apple interface that is not documented. A macOS update can break it.

## More

- [Architecture](docs/architecture.md): how it works
- [Development](docs/development.md): building, testing and the rules of the code
- [Protocol](docs/PROTOCOL.md): what the two apps send each other
- [Measurements](docs/measurements.md): results from the real Macs

## License

[GPL-3.0](LICENSE). Code from other projects is listed in [THIRD_PARTY.md](THIRD_PARTY.md).
