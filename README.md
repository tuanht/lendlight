# Lendlight

Use an iMac 5K as a sharp display for another Mac, over one Thunderbolt cable.

Lendlight is two small apps. **Lendlight** runs on the Mac that sends the picture. **Lendlight Display** runs on the iMac. Both live in the menu bar. The picture is sent without video encoding.

## Status

This is early software. Its author has used it on one pair of Macs:

- MacBook Pro (M1 Pro) with macOS 27
- iMac 5K (2019, Intel) with macOS 15.8.3

| | State |
|---|---|
| Connecting, disconnecting and connecting again | Works |
| 2560 × 1440 | Looks good |
| 2048 × 1152 | Looks good. By eye, about 98% as sharp as the iMac's own setting |
| The other sizes that were tried | Fine |
| Brightness keys, and one brightness for both screens | Works on the author's Macs |
| Keyboard and trackpad sharing | Works on the author's Macs. Off by default. Not tried: Vietnamese and other typing methods, the lock screen, and taking the Accessibility permission away while it runs |
| Trackpad gestures | Swiping between desktops, Mission Control, show desktop, pinch, rotate and double-tap to zoom work on the author's Macs |
| Mac mini | Not tried |

Other Macs and macOS versions are untried.

## What you need

- A Mac with Apple silicon and macOS 14 or later
- An iMac 5K with macOS 13 or later
- A Thunderbolt cable between them
- To build: Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and your own Apple Development certificate

## Install

There is no download. You build both apps on the sending Mac.

1. On the iMac, turn on **Remote Login** in **System Settings > General > Sharing**.
2. In the project folder, copy `.env.example` to `.env`. Fill in your Apple Development team ID as `DEVELOPMENT_TEAM`, and the iMac's `user@host` as `IMAC_HOST`.
3. Install the iMac's app. This copies Lendlight Display to `~/Applications` on the iMac:

   ```sh
   brew install xcodegen
   scripts/deploy-receiver.sh
   ```

4. Build the Mac's app and put it in Applications:

   ```sh
   xcodebuild -scheme Sender -configuration Release -destination 'generic/platform=macOS' \
       -derivedDataPath build build
   ditto build/Build/Products/Release/Lendlight.app /Applications/Lendlight.app
   ```

Keep signing with the same certificate. Otherwise macOS asks for the permissions again.

To update, quit both apps and run the same steps. Update the iMac first.

## First connection

1. Connect the Thunderbolt cable.
2. Open **Lendlight Display** on the iMac, then **Lendlight** on the Mac.
3. On the Mac, click **Connect display**.
4. On the iMac, click **Allow**.
5. Allow the permissions that macOS asks for.

After that, the two connect by themselves over the cable. They never use Wi-Fi. **Open at login** is turned on in both apps with the first approval.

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

### Speed and GPU use

At 2560 × 1440, with an earlier build, over the author's cable:

| Content | Frames shown a second | Median delay | GPU in use on the MacBook |
|---|---|---|---|
| Full-screen clip, 60 seconds | 58 on average | 20 ms | 53% |
| Full-screen scrolling | 58 on average | 15 ms | Not measured with this build |

Delay counts from when macOS shows the frame on the virtual screen until the iMac shows it. The GPU figure includes drawing the content itself. In full motion the picture has less color detail for a moment. It returns to full color when the motion stops.

Speed and GPU use at the other four sizes are not measured. Extra battery use is not measured either. Keep a MacBook on its charger. The details are in [measurements](docs/measurements.md).

## Leaving the picture on the iMac

Move the iMac's own mouse quickly, or press Escape on its keyboard. A bar appears with **Disconnect display**. Control-Option-Command-D does the same while the picture is in front.

## Brightness

- **Keys:** with the pointer on the iMac, the brightness keys change the iMac. With the pointer on the MacBook, they change the MacBook. Shift and Option give quarter steps.
- **Unify brightness:** a switch in Lendlight's window, off by default. While it is on, both screens have the same level, and the keys change both, wherever the pointer is. The MacBook's light sensor adapts both. While it is on, the iMac's automatic brightness is switched off, and put back afterwards. If that fails, Lendlight shows how to do it by hand. System Settings on the iMac can show an old value while it is open. Close and open it again to see the real one.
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

**Typing method:** the iMac's own input source turns keys into text. For Vietnamese, for example, turn on the same typing method on the iMac, under **System Settings > Keyboard > Text Input**. An app such as EVKey or OpenKey has to run there too.

**Gestures:** moving, clicking, dragging and scrolling are carried to the iMac. So are pinch, rotate, double-tap to zoom, swiping between desktops, Mission Control, and showing the desktop with thumb and three fingers. Force click is not carried over. The power button and Touch ID stay on the Mac.

## Lock screen, login and lid

- **Lock screen:** it is meant to show on the iMac. This has not been checked.
- **Login screen after a restart:** it does not show on the iMac. On a MacBook, log in on its own screen. On a mini, type your password without seeing it, or plug in a monitor. FileVault's unlock screen is the same. The iMac has to be logged in too.
- **MacBook with the lid closed:** not tested and not promised. Use it with the lid open.

## Other limits

- Protected video, such as from streaming services, is expected to show black.
- No sound, no copying of files or text between the Macs, no HDR, and one iMac at a time.
- Color has not been compared with the iMac's own.
- Long runs of many hours have not been tested.
- The virtual display uses an Apple interface that is not documented. A macOS update can break it.

## Documents

- [Design](docs/superpowers/specs/2026-12-27-lendlight-design.md) and [UI design](docs/superpowers/specs/2026-12-28-lendlight-ui-design.md)
- [Build plan](docs/superpowers/plans/2026-12-27-lendlight-plan.md)
- [Measurements](docs/measurements.md)
- [Protocol](docs/PROTOCOL.md)

## License

[GPL-3.0](LICENSE). Code from other projects is listed in [THIRD_PARTY.md](THIRD_PARTY.md).
