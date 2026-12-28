# Measurements

Results from the real Macs. Empty parts are not measured yet.

## The Macs

| | Sending Mac | iMac |
|---|---|---|
| Model | MacBook Pro, M1 Pro (MacBookPro18,3) | iMac 5K 2019, Intel (iMac19,1) |
| macOS | 27.0.1 (26A434) | Sequoia 15.8.3 (24H241) |
| Address | | `tuan@192.168.1.117` |
| Cable interface | `bridge0`, MTU 1500 | `bridge0`, MTU 1500 |
| Address on `bridge0` | 169.254.193.142 | 169.254.201.197 |
| Xcode | 27.3 (27C47) | |

Apple Team ID: `TF8DLLXVAJ`. Remove it and the address before the repository becomes public.

Thunderbolt cable: Belkin F2CD084.

## Tests before building, December 28, 2026

- **iMac automatic brightness** (`scripts/imac-auto-brightness-test.sh`): PASS. The brightness stayed the same with the sensor covered.
- **Display sizes** (`scripts/display-sizes-test.sh`, on the MacBook): PASS, by Tuan's decision. 2560 x 1440 and 2048 x 1152 are offered. The screenshot of System Settings shows a row of four sizes for the screen named iMac, with 2560 x 1440 third and More Space last. The script's own output was not saved.

## Gate 1: cable speed

**Result, December 28, 2026: 22.01 Gbit/s to the iMac over one connection, the median of three runs.** That is above 11 Gbit/s, so the work goes on, and the target for full-screen motion is 55 fps or more.

Measured with `linktest run --seconds 30` in a Release build, over `bridge0` with MTU 1500. The MacBook was on AC power.

| Run | To iMac | From iMac | Delay idle, median / 99% | Delay under load, median / 99% |
|---|---|---|---|---|
| 1, one connection | 22.04 Gbit/s | 17.90 Gbit/s | 0.205 / 0.312 ms | 1.592 / 2.015 ms |
| 2, one connection | 22.01 Gbit/s | 17.51 Gbit/s | 0.205 / 0.319 ms | 1.598 / 1.915 ms |
| 3, one connection | 22.00 Gbit/s | 17.99 Gbit/s | 0.204 / 0.310 ms | 1.596 / 1.919 ms |
| Four connections | 21.77 Gbit/s | 13.95 Gbit/s | 0.203 / 0.322 ms | 6.364 / 25.290 ms |

- **Connections:** four are no faster than one, and the delay under load is higher. One is enough.
- **Tool limit:** over loopback on the MacBook, `linktest` reaches 31.5 Gbit/s with one connection and 35.6 with plain sockets, so the MacBook's side doesn't limit the result. Plain sockets were not measured over the cable, because one connection passed 11 Gbit/s.
- **Full color:** a whole 5K frame is 354 Mbit, so 60 a second need 21.2 Gbit/s. The cable reaches that only just, without room to spare. Reduced color for full-screen motion is still needed.
- **"Network is down":** Network.framework on the iMac reports this each time a from-iMac test closes its connections. Neither Mac logged a lost link, so an app must not take this error alone as a pulled cable.
- **Firewall:** the iMac's firewall drops connections to a program without a code signature, even one that is allowed in its list ("Designated requirement not obtained for flow"). An unsigned build has no signature for Intel. `codesign -s - -i dev.lendlight.linktest` on a copy of `linktest` fixed it, and the iMac allows that program.

## Virtual display

Measured on December 28, 2026 on the MacBook with macOS 27.0.1, with a signed Release build of Sender.

- **Properties of `CGVirtualDisplayDescriptor`:** `displayInfo` (read-only), `vendorID`, `productID`, `serialNumber`, `serialNum`, `name`, `sizeInMillimeters`, `maxPixelsWide`, `maxPixelsHigh`, `redPrimary`, `greenPrimary`, `bluePrimary`, `whitePoint`, `queue`, `terminationHandler`.
- **Color:** the primaries and the white point exist. Sender sets Display P3, and the system log shows that macOS takes the values.
- **`--display-test`:** PASS, four runs in a row, three of them started with `open`.

| Step | Result |
|---|---|
| Offered as Retina sizes | 1600 x 900, 2048 x 1152, 2560 x 1440, 2880 x 1620, 3200 x 1800 |
| After creation | 2560 x 1440 points, 5120 x 2880 pixels, 60 Hz, not mirrored |
| Select 2048 x 1152 | 2048 x 1152 points, 4096 x 2304 pixels, not mirrored |
| Select 2560 x 1440 | 2560 x 1440 points, 5120 x 2880 pixels, not mirrored |
| Release while the app runs | The screen disappears after 0.10 to 0.13 seconds. No helper process is needed |

- **The built-in screen** kept its size, its place and its role as main screen.
- **Mirroring (`--mirror-test`):** PASS. Mirrored onto the main screen on purpose, the virtual screen detached itself within 0.36 seconds.
- **Main thread:** an app learns of a new screen's sizes only while its main run loop is free. When the waiting code ran on the main thread, one of two starts found no sizes at all, even with a nested run loop. `VirtualDisplay` is therefore created and changed on another thread.

### Capture test

`Lendlight.app --capture-test [size]` on the MacBook, December 28, 2026, started with `open`, Screen Recording allowed. A red square of 100 x 100 points moves 10 times.

| Size | Drawn | `contentScale` | Changed per move, wallpaper still | Result |
|---|---|---|---|---|
| 1600 x 900 | 3200 x 1800 | 1.6 | 1.4 to 1.6% | PASS |
| 2048 x 1152 | 4096 x 2304 | 1.25 | 0.8 to 1.2% | PASS |
| 2560 x 1440 | 5120 x 2880 | 1 | 0.5 to 0.6% | PASS |
| 2880 x 1620 | 5760 x 3240 | 0.889 | 0.4 to 0.5% | PASS |
| 3200 x 1800 | 6400 x 3600 | 0.8 | 0.3 to 0.4% | PASS |

- **Unit:** the change list is in pixels of the captured 5120 x 2880 picture, also when macOS scales. At scaled sizes it can have fractions, which are rounded outward.
- **Tight changes:** the list covers the square's old and new place and little else. This answers open question 1 for a simple case.
- **Scaling:** macOS fills the whole 5120 x 2880 picture at every size.
- **3200 x 1800 works on the M1 Pro,** so the 3008 x 1692 fallback isn't used here.
- **First frame:** its change list can hold only an empty rectangle. The first frame has to count as changed everywhere.
- **Moving wallpaper:** in two of the five runs, the whole screen changed 60 times a second for the first few seconds, everywhere except under the square. This Mac uses an aerial video wallpaper, which is the likely cause. For Gate 2, use a still wallpaper for both apps.
- **Not done yet:** picking the sizes by hand in System Settings while the picture is captured (Task 5 step 6). It is done together with Task 6, once the picture shows on the iMac.

## First picture on the iMac

Measured on December 28, 2026 over the cable, 2560 x 1440 at 5120 x 2880 pixels, full color, signed Release builds. The iMac has a Radeon Pro 570X.

- **`--verify`, 60 seconds:** 55 `match`, 0 `MISMATCH`, with 25 seconds of full-screen scrolling, 15 seconds of partial scrolling, and an almost still screen.
- **Sharpness:** the receiver logs `1:1`. The picture, the window, the screen and the panel all have 5120 x 2880 pixels.

Full-screen scrolling, every tile changes, by the number of frames under way:

| Under way | fps | Median delay |
|---|---|---|
| 2 | 24 | 81 to 97 ms |
| 3 | 31 to 36 | 88 to 105 ms |
| 4 | 32 to 35 | 118 to 128 ms |

- **The sender uses 3.** More only adds delay.
- **The slow stage is uploading on the iMac,** 14 to 20 ms per whole picture. Decoding takes about 9.5 ms, waiting for the screen about 20 ms, encoding on the MacBook 13 to 14 ms.
- **Partial scrolling,** 900 x 700 points: 50 to 51 fps, 30 to 39 ms, with `--verify` on.
- **The targets of 55 fps and 30 ms are not met yet.** Task 7 works on them.

Tuan's test on both Macs, December 28, 2026:

| Check | Result |
|---|---|
| 2560 x 1440, sharpness | Good |
| Sizes picked in System Settings while the picture shows | All good, except that 2048 x 1152 is a bit blurry. The same size as the iMac's own setting is sharp. macOS enlarges the picture on the MacBook for now. Task 14 changes that |
| Control-Option-Command-D on the iMac's keyboard | The picture closes and stays closed |
| Cable unplugged and plugged in | The picture comes back by itself |

**After a pause** (fix of the late confirmation, `961dffe`): a small square changed 13 times, 3 seconds apart. The delay was mostly 17 to 33 ms, once 70 ms. Before the fix it was about 500 ms. No frame was logged as not shown.

## Gate 2: GPU use next to DisplayBridge

Measured on December 28, 2026 with `scripts/gpu-test.py` on the MacBook Pro M1 Pro, charger connected, both at 2560 x 1440 (5120 x 2880 pixels). DisplayBridge 1.7 with Tuan's own settings; its color mode wasn't noted. One run each, about 50 to 60 seconds per phase.

| Phase | App | GPU power | GPU active | App CPU | WindowServer CPU |
|---|---|---|---|---|---|
| Still page | DisplayBridge | 3723 mW | 76.4% | 46% | 55% |
| | Lendlight | 10 mW | 1.9% | 1.4% | 46% |
| Scrolling | DisplayBridge | 5666 mW | 78.4% | 55% | 50% |
| | Lendlight | 684 mW | 44.8% | 302% | 34% |
| Video | DisplayBridge | 6445 mW | 79.5% | 53% | 50% |
| | Lendlight | 859 mW | 49.1% | 324% | 34% |

- **Result: PASS.** While still and while scrolling, GPU power and GPU active time are each more than a quarter lower.
- **DisplayBridge's still page** was checked, because it looked high: without its screen, the GPU was at about 6% in another reading (`ioreg`), and at 62 to 77% as soon as the screen was back.
- **Not a like-for-like frame rate:** Lendlight sent 34 fps while scrolling and 25 to 27 fps in the video. DisplayBridge's frame rate is unknown.
- **CPU:** Lendlight uses about three cores while the whole screen changes. The power of the CPU and of the video encoder wasn't measured, so the total power is unknown.
- **`--whole-frames`** wasn't measured: the script didn't start the second run. That is fixed, and it now records CPU power too.
