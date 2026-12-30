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

## Full-screen motion after Task 7

Measured on December 28, 2026 over the cable, 2560 x 1440 at 5120 x 2880 pixels, signed Release builds, 3 frames under way. One run each unless noted. This was the build of `fc203cf`; the section after this one has the newer numbers.

**How to read the delay.** "Delay" counts from the time at which macOS says it shows the frame on the virtual screen until the iMac shows it, as in the tables above. macOS delivered the frames about 15 ms before that time, so "since delivery" is about 15 ms longer. A delay is the median of one second. The table shows the lowest and highest second, and the median second.

| Content | Sent | Shown | Delay | Since delivery | CPU sender / receiver |
|---|---|---|---|---|---|
| Clip that changes every pixel, 60 s | 57 to 61 fps, median 60 | 53 to 61 fps, mean 58.2 | 7 to 27 ms, median 17 | 22 to 42 ms, median 32 | 91% / 117% |
| Scrolling the full screen, 24 s | 59 to 60 fps | 55 to 61 fps, mean 57.7 | 11 to 21 ms, median 15 | 25 to 36 ms, median 30 | 99% / 105% |
| Aerial video, 20 s | 59 to 60 fps | 53 to 60 fps, mean 58.0 | 15 to 35 ms, median 18 | 30 to 50 ms, median 33 | 96% / 127% |
| Part of the screen moves, full color, 14 s | 60 fps | 56 to 60 fps, mean 58.3 | 3 to 23 ms, median 14 | 18 to 38 ms, median 26 | 147% / 72% |
| Still picture | 0 fps | 0 fps | | | 1 to 4% / 0 to 3% |

- **The 60 seconds:** one switch to NV12, none back until the pause. 2 of 59 seconds showed fewer than 55 frames, both 53.
- **The delay doesn't grow.** It drifts within one refresh of 16.7 ms, because the two screens don't run in step.
- **Single frames can take longer than 30 ms.** That happened in 28 of 59 seconds, the worst took 51 ms. Since delivery, the median itself was above 30 ms in 33 of 59 seconds.
- **After the pause:** the switch back came 0.17 seconds after the clip stopped, the first full-color frame after 0.23 seconds. In separate runs with `--verify`, the paused picture was a `match`, and no run showed a `MISMATCH`.
- **GPU in use** (`ioreg`, median, MacBook / iMac): clip 43% / 8%, scrolling 28% / 7%, video 34% / 8%, still picture 5% / 0%. The MacBook's number includes drawing the content itself. It isn't comparable with the power in Gate 2.

Per whole picture, median of the 60 seconds:

| Stage | Before, full color | Now, NV12 |
|---|---|---|
| Comparing | | 6.7 ms |
| Encoding | 13 to 14 ms | 2.4 ms |
| Decoding | 9.5 ms | 4.6 ms |
| Uploading, now a copy by the GPU | 14 to 20 ms | 1.9 ms |
| Waiting for the screen | about 20 ms | 16.9 ms |

The stages overlap now, because a frame goes out in parts.

**What comparing the tiles costs,** with and without it:

| Content | With | Without |
|---|---|---|
| Clip, 2 runs each | comparing and encoding 10.4 and 10.5 ms, sender 98 and 96% CPU | 7.5 and 6.8 ms, 78 and 80% CPU |
| Part of the screen moves | 7.1 ms, 539 tiles, 147% CPU | 6.4 ms, 667 tiles, 156 and 157% CPU |
| A small square, 5 times a second, 2 runs each | about 2.5 ms, 4 tiles, 2 and 6% CPU | about 2.4 ms, 4 tiles, 2% CPU |

- **With full motion it costs more than it saves:** about 3 ms and a fifth of a core, as every tile changed anyway. The frame rate stayed the same.
- **It saves a little** when part of the screen moves, and nothing measurable with a small square.

**Frames under way,** clip, 2 runs each: with 2, 53 to 60 fps were sent and frames were held back. With 3 and 4, 60 fps. 4 brought no more shown frames than 3 (57.4 and 57.5 against 59.2 and 58.0). It stays at 3.

**Changing the format** took 36 to 123 ms until the first frame in the new format, also on a still screen.

**One small change after 2 or 3 seconds without any:** mostly 48 to 66 ms until the confirmation, some 4 to 16 ms. In the slow cases macOS gave no display time for the first draw, and the confirmation came from the repeat 50 ms later. The next section shows when the picture itself appears.

## Full-screen motion, comparing only a sample

The next section has newer numbers. Measured on December 28, 2026 with `746810c`, set up as in the section above. In full motion the sender now compares about 6% of the tiles, and sends the others without comparing or copying them.

| Content | Sent | Shown | Delay | Since delivery | CPU sender / receiver |
|---|---|---|---|---|---|
| Clip that changes every pixel, 60 s | 59 to 61 fps | 50 to 61 fps, mean 56.9 | 13 to 36 ms, median 19 | 28 to 50 ms, median 34 | 78% / 124% |
| Scrolling the full screen, 24 s | 59 to 61 fps | 54 to 61 fps, mean 56.8 | 11 to 24 ms, median 21 | 26 to 39 ms, median 36 | 97% / 103% |
| Part of the screen moves, 3 runs of 12 s | 59 to 61 fps | means 59.0, 57.6 and 54.1 | medians 15, 22 and 27 ms | medians 30, 37 and 42 ms | 133 to 138% / 69 to 70% |

- **The 60 seconds:** one switch to NV12, none back until the pause. 10 of 59 seconds showed fewer than 55 frames. 6 of 58 seconds had a median delay above 30 ms, and since delivery 48 of 58. The worst frame took 66 ms.
- **This is weaker than the 60 seconds before,** though the sender does less. Alternating runs of 13 seconds with the sender before and after this change showed no difference: 53.4, 56.8 and 57.9 fps shown before, 56.8, 55.0, 58.6 and 56.0 after. The result varies from run to run.
- **The pause:** first full-color frame after 0.28 seconds in both the 60 seconds and a run with `--verify`, where the paused picture was a `match`.
- **GPU in use** during the clip: 49% on the MacBook, 7% on the iMac.

**What comparing costs in full motion,** clip, 12 seconds each:

| | Comparing and encoding | Sender CPU |
|---|---|---|
| Every tile compared (section above) | 10.4 and 10.5 ms | 96 and 98% |
| A sample compared | 7.3, 7.4 and 7.3 ms | 79 to 83% |
| Nothing compared, in the same session | 8.3 and 8.4 ms | not read |

The log still shows about 5 ms for comparing. Nearly all of it is the wait until macOS has finished the captured picture, which the first step to read it always pays. With that wait taken out, comparing took 0.6 ms. While scrolling, about a fifth of the tiles don't change, so there every tile is still compared.

### One small change after 2 to 3 seconds without any

The confirmation takes 50 to 66 ms, but the picture is on the screen about 50 ms earlier.

- **Why the confirmation is late:** after more than about a second without a draw, macOS gives no display time for the next one. The confirmation then comes from the repeat 50 ms later.
- **Why it was faster in Task 6:** about once a second, macOS delivers a frame in which nothing really changed. The sender used to send it, which kept the iMac drawing. Now such tiles are dropped. With the comparison turned off, 2 of about 37 draws had to be repeated in two runs of 21 seconds, instead of 9 of 12.
- **When the picture appears:** the iMac releases the surface of the previous picture once the new one is on the screen. In 30 of 35 draws with a known display time, that was within 0.4 ms of it. In the other 5 it was 33 ms later, never earlier.

| Draw without a display time | Picture on the screen | Confirmed |
|---|---|---|
| 1 | 13.6 ms after the draw | 64.1 ms |
| 2 | 13.8 ms | 64.6 ms |
| 3 | 12.2 ms | 62.6 ms |
| 4 | 6.2 ms | 56.8 ms |
| 5 | 6.1 ms | 56.2 ms |

## Full-screen motion, no draws right before a refresh

Measured on December 28, 2026 with `98f8204`, set up as above. One run each.

| Content | Sent | Shown | Seconds below 55 shown | Delay | Seconds with a median above 30 ms | Worst frame | Since delivery | CPU sender / receiver |
|---|---|---|---|---|---|---|---|---|
| Clip that changes every pixel, 60 s | 58 to 62 fps | 55 to 61 fps, mean 58.4 | 0 of 58 | 11 to 31 ms, median 20 | 1 of 58 (30.9 ms) | 52 ms | 26 to 43 ms | 75% / 121% |
| Scrolling the full screen, 24 s | 59 to 61 fps | 56 to 60 fps, mean 58.5 | 0 of 20 | 10 to 25 ms, median 15 | 0 of 20 | 50 ms | 26 to 40 ms | 100% / 106% |
| Part of the screen moves, 12 s | 59 to 60 fps | 58 to 61 fps, mean 59.8 | 0 of 8 | 14 to 16 ms, median 16 | 0 of 8 | 31 ms | 30 to 32 ms | 132% / 71% |

- **The 60 seconds:** one switch to NV12, none back until the pause. In 44 of 58 seconds at least one frame took longer than 30 ms. Since delivery, the median was above 30 ms in 44 of 58 seconds.
- **The pause:** first full-color frame after 0.28 seconds, and after 0.24 seconds in a run with `--verify`. There the paused picture was a `match`: 10 `match`, 0 `MISMATCH`.
- **GPU in use** during the clip: 53% on the MacBook, 8% on the iMac.

### Why frames were lost on the iMac

A trace of every frame on the iMac showed it, in a run of 40 seconds:

- **A draw 0.5 to 2 ms before a refresh often misses the next refresh too.** It is too late for the one that is coming, but it should be in time for the one after. In three runs, 139 of 294 such draws missed that as well. Draws at other times rarely did.
- **Then a frame is dropped to catch up.** The frames after it wait one refresh longer, until `DrawSchedule` lets one be replaced. That was so for 95 of the 96 lost frames.
- **The clocks of the two Macs drift.** The iMac refreshes every 16.671 ms, and frames came every 16.658 to 16.667 ms. So the time between arrival and refresh moves by 0.3 to 0.8 ms a second, and goes once around in 21 to 63 seconds. That is why whole seconds were good or bad, and runs differed.
- **Now such a frame is drawn 0.5 ms after the refresh.** It couldn't have made that refresh anyway.

Old and new receiver in turns, the clip for 25 seconds, 20 of them counted:

| Receiver | Never drawn | Shown, mean | Seconds below 55 | Seconds with a median above 30 ms |
|---|---|---|---|---|
| Old | 63 and 56 | 56.4 and 56.6 fps | 4 and 4 | 3 and 2 |
| New | 38 and 10 | 57.6 and 59.1 fps | 1 and 0 | 1 and 1 |

In the new receiver's one second below 55, the sender itself paused for 0.18 seconds.

**Not done:** frames are still dropped when they arrive 4 to 9 ms before a refresh. Not catching up there would save most of them, 35 down to 3 in a replay of the worst run, for up to 1.4 ms more delay in the median. The delay has no room for that.

## Local network access refused

Seen on December 28, 2026 on the MacBook with macOS 27.0.1, with a signed Release build of Sender. Nobody had changed the
permission since the last build that connected, but macOS refused the new one, as it had for 8 minutes after an earlier build.

- **Looking:** `NWBrowser` stays `ready` and finds the iMac with its TXT record. Resolving the service works too.
- **Connecting to the Bonjour service:** the path of the connection is satisfied, and it stays in `preparing` without an error.
  The system log shows "Local network prohibited" only for the addresses under it.
- **Connecting to the address:** `unsatisfiedReason` is `localNetworkDenied` at once. So Sender resolves the service itself, and
  logs `localNetworkRefused` within a second of its start.
- **Not measured yet:** the switch turned off, for each of the two apps.

## Finding the iMac

Measured over the cable with the classes of Sender in a test program, because macOS refused Sender itself. The iMac was found
18 to 28 ms after the start, with the cable already in, and connected after 31 to 51 ms.

## Display sizes sent at their own size

Tried by Tuan on December 28, 2026 on both Macs, version `7a1323f`. The MacBook sends 2048 x 1152 as 4096 x 2304, and the
iMac enlarges it with the bicubic shader. By eye, nothing was timed.

| What | Result |
|---|---|
| 2048 x 1152, small text | About 98 percent as sharp as the iMac's own setting. Before, it was a bit blurry |
| The other sizes Tuan tried | Fine |
| Disconnect and connect at 2048 x 1152 | Good, and Lendlight had saved that size |

Not checked yet: ten picks of each size, a pulled cable, sleep, a restart, a 4:3 size, `--verify`, GPU use, and
the frame rate at each size.

## Brightness on the real Macs, December 29, 2026

Measured with `--brightness-test` in signed Release builds of `d448da6`.

- **MacBook: PASS** on the second run. In the first one, nothing changed and no key arrived. With automatic brightness on, covering the sensor moved the level from 0.67 to about 0.62 and back. macOS sent a message about every 0.1 seconds. The brightness keys arrive as system-defined events (type 14, subtype 8, codes 2 and 3), also while held, and never as ordinary keys 144 and 145. Which keyboards were used wasn't noted.
- **iMac, automatic brightness on: PASS.** After a forced quit in the middle of a step, the next start gave back the level and the automatic setting. One step up, one down and back read 0.5625, 0.4375 and 0.5000. The app also saw the switch in System Settings go off and on.
- **iMac, automatic brightness off: PASS.** The level and the setting were given back, and the setting stayed off.
- **Smoothness:** read about every 20 milliseconds, the level moved evenly, without a jump.
- **The iMac still adapts afterwards.** A phone's light on the sensor raised the level from 0.50 to about 0.65, and it fell to 0.41 without the light. Covering the sensor for 15 seconds changed nothing.

## Gestures on the real Macs, December 29, 2026

Measured with `--input-test gestures spread up-down sideways` on the code of `3808513`, in two runs. The MacBook ran macOS 27, the iMac 15.8.3.

- **Following:** in the second run, the iMac followed the fingers with all three: spread and pinch with thumb and three fingers, swipes up and down, and swipes sideways. In the first run, which was stopped early, the answer for the first two was no.
- **Direction:** sideways was right. Up and down went the wrong way, and so did spread by the answer in the test. The sign was turned around for both afterwards, and with `04fe44d` installed on both Macs, all of them went the right way in the app.
- **The MacBook:** it didn't react to any of them, and its own gestures worked after each part. So it doesn't need the last event of a swipe.
- **Getting stuck:** never, in roughly 60 swipes up or down, 45 sideways and 35 spreads, and after control ended 25 times in the middle of a gesture. The plan asked for 50 of each and 20 ends for each. The parts were ended earlier.
- **The iMac's log:** every gesture was brought to an end, and every step was played.
- Not tested: the keyboard shortcuts in place of a swipe.

A third run the same day, with `pinch double-tap rotation`. The iMac ran `04fe44d`, the MacBook `fe4e255` with its questions translated.

- **Following and direction:** pinch and rotation followed the fingers and went the right way. Double tap zoomed in and out again each time.
- **The MacBook:** it didn't react to any of them, and its own gestures worked after each part.
- **Getting stuck:** never, in 24 pinches, 31 rotations and 13 double taps in their own parts, and after control ended 11 times in the middle of a pinch and 5 times in the middle of a rotation. The plan asked for 50 of each and 20 ends each for pinch and rotation. The parts were ended earlier, so the test's own result is "NOT TESTED: no FAIL, but too little data".
- **Pinch and rotation interrupt each other:** the fingers often do a little of both. A pinch began during a rotation and cancelled it 18 times in the rotation part, and a rotation cancelled a pinch 8 times in the pinch part. It wasn't noticed as a fault.
- **The iMac's log:** every gesture was brought to an end, and every step was played.

## Unified brightness on the real Macs, December 29, 2026

Used by hand with `55e8e44` in both apps. Levels were read once a second on both Macs with macOS's own `corebrightnessdiag`.

- **Light sensor:** a phone's light on the MacBook's sensor moved it from 0.44 to 0.92 and back within about 16 seconds. The iMac followed to 0.91 and back, about in the same second.
- **Keys and slider:** keys moved both screens. The slider in the iMac's System Settings moved the MacBook too. A key with Shift and Option was a quarter step (0.563 to 0.578).
- **Cable out:** the iMac went back to its earlier level, 0.704, with automatic brightness on. Unified again after the cable was back.
- **Pause:** turning on automatic brightness on the iMac paused it, and it stayed on through a closed lid. **Unify Again** went on.
- **Lid closed:** the iMac got automatic brightness back until the lid was open again.
- **Failed switch,** made with `--fail-automatic-switch`: the instructions, the way to the iMac's settings and all ways back worked.
- **Display sleep:** both screens had the same level afterwards, 0.661.
- **Crash,** made with `kill -9` while unified: PASS with the copy that launchd had started. A new copy ran after 0.3 seconds, the earlier level was back after 0.9 and automatic brightness after 1.1. Both screens were unified again after 5 seconds.
- **Crash of a copy that the user opened:** launchd doesn't open it again, also not when **Open at login** was turned on while it ran. Opened by hand, it repaired the brightness in 0.8 seconds.

## Keyboard and trackpad on the real Macs, December 29, 2026

Measured with `--input-test` on the code of `dad1e7c`, with the MacBook's questions translated.

- **Nothing lost:** 0 packets missing and 0 out of order in the four measured parts, with 5151 movements and 4334 scroll steps. The iMac's pointer was never away from where the MacBook sent it.
- **Delay:** the iMac answered after 1.1 to 1.3 ms at the median and 3.8 to 4.6 ms for 99%. From the event to the network took 0.14 ms, and from the arrival until it was played 0.1 ms.
- **Evenness:** the time between two movements differed by at most 1.7 to 1.8 ms for 99%. While a video played on the iMac, it was 3.8 ms, over the target of 2 ms. Tuan saw a smooth pointer there too.
- **Fine movement: not reached.** The delta fields had no fractions in 314 and 395 readings, and neither did the fields 170 and 171. Only the pointer's place has them, and it stands still while the MacBook controls the iMac. The delta fields add up to the pointer's way within a few points. So slow movement goes in whole points on the iMac, against about 0.3 to 0.4 points at a time on the MacBook. Tuan noticed no difference: slow pointing was smooth.
- **Scrolling:** the direction, the run-out and the bounce were right, with "Natural scrolling" set differently on the two Macs.
- **Forced quit:** after `kill -9` on the MacBook's app while it controlled the iMac, the pointer, trackpad and keyboard worked again. The time wasn't measured.

## The MacBook's pointer in full screen, December 29, 2026

Tuan saw a second pointer on the MacBook after pushing through the edge from a full-screen app. It was measured with a diagnostic copy of the app that moved the pointer by itself, through macOS's input system, with a full-screen test window in front.

- **Cause:** macOS hid the pointer as asked, but showed it again 60 to 210 ms later in full screen. The iMac is arranged above the MacBook, so the push goes to the top edge, where the menu bar comes out. After Control-Option-Command-K it stayed hidden.
- **Before:** visible in 4 of 5 rounds. Moving the pointer away from the edge didn't help.
- **After:** the app looks every 50 ms and hides it again. Hidden at the end of 15 of 15 rounds, two of them with several seconds of movement. It can still be seen for about 20 to 50 ms once. It was visible again after control ended.
- **Not measured:** the movement of the second pointer that Tuan saw. In these rounds it stood still.
- **Confirmed by hand:** with the fix installed, Tuan saw no second pointer in full screen any more.

## Crossings, keys and a frozen app, December 29, 2026

Measured with the same diagnostic copy, which moved the pointer and pressed keys by itself.

- **Keys:** a sentence typed 5 times arrived on the iMac without a fault. F18, held down when control ended, was let go on the iMac 10 of 10 times, and the MacBook's app in front got no key. Control-Option-Command-K began and ended control 10 of 10 times each.
- **Frozen app:** with `kill -STOP` while it controlled the iMac, the guard ended the app and the pointer was back after 3.0 and 3.35 seconds.
- **Found and fixed: control began again by itself.** The first movement after the pointer comes back can carry a large jump that nobody made, such as 377 points towards the edge. It counted as a push. It happened in every round that came back in the right corner after a small sideways movement. The first movement is no push any more.
- **Found and fixed: a pause after coming back.** macOS ignored the trackpad for about a quarter of a second after the app had put the pointer at the edge.
- **Only in the test:** in these rounds the pointer jumped down with its first movement after coming back, by as much as it had moved on the iMac. With the real trackpad it doesn't: Tuan saw the pointer go on from the top edge.
- **After both fixes:** 50 of 50 crossings there and back worked, 25 of them from a full-screen app and 20 of them in the right corner. The MacBook's pointer was hidden while controlling and visible afterwards each time.
- **Connect and quit:** the real app connected and ended 7 of 7 times while the picture was shown, 4 of them by being asked to quit after 5 seconds. The virtual display was removed each time. The picture stood still at most of these ends, so quitting during motion isn't covered. The iMac app used 13 MB before, up to 135 MB in between, and 22 MB 5 seconds after the last one.
- **Forced quit of the iMac's app,** made with `kill -9` while it was controlled and F18 was down: launchd opened a new copy within a second, and F18 was let go at once. The MacBook had its input back, and control worked again 6 seconds later. The MacBook's pointer was still hidden 0.1 seconds after control ended. That didn't come back in 12 normal ends and 12 ends by silence, where it was visible within 5 ms. The cause isn't known. A terminal was in front, and those can hide the pointer after typing.
- **Window closed:** the same connection stayed open for the whole watch of 10 minutes and 27 seconds.
- **Cable pulled with A held,** while controlling the iMac, by hand: the first try isn't counted, because the connection never ended. In the second the cable was out for 17 seconds. The connection ended within half a second of that and was there again 2 seconds after the cable was back. Tuan reported no fault.
- **Not tested:** taking the Accessibility permission away while the app runs. macOS can stop all input then. The app looks once a second and removes its taps, but that wasn't tried on a real Mac.

## Brightness while connecting and disconnecting, December 29, 2026

The installed apps were started and ended by a script, and both screens were read about ten times a second. Ending the app stands for disconnecting here. The iMac's automatic brightness was on before each round.

| | Unify brightness off, 5 rounds | Unify brightness on, 5 rounds |
|---|---|---|
| iMac's level | 0.424 all the time | From 0.424 to the MacBook's 0.571 in about 0.9 seconds, evenly, never higher |
| iMac's automatic brightness | On all the time | Off while connected |
| After the end | Unchanged | 0.424 and automatic brightness on again, 5 of 5 |

The MacBook's level never changed. Rounds with the iMac's automatic brightness off before connecting were not made.

## Keeping the iMac unlocked

December 30, 2026, version `9279dc8`, with **Keep this iMac unlocked while a Mac is connected** on, and the MacBook on its charger.

- **Before:** the MacBook's screen went to sleep at 10:25, and the iMac locked in the same second.
- **Now:** the MacBook's screen was off for 4 minutes (12:07:43 to 12:11:41). The iMac's screen never went to sleep, and the iMac didn't lock, although it locks after 1 minute.
- **By eye:** Tuan saw the iMac go dark. A key on the iMac's own keyboard brought the brightness back. After the MacBook woke, the picture came back by itself, without the desktop in between.
- **Cable pulled while dark:** the iMac's screen went to sleep at 12:16:11 and locked, as designed. After the cable was back, the MacBook connected by itself.
- **Not tried:** the iMac showing its own desktop meanwhile, and the MacBook on battery.

## Shorter delay, a throwaway test, December 30, 2026

Changed copies of both apps, 2560 x 1440 at 5120 x 2880 pixels, 25 seconds per run. The installed apps don't have these changes.
A small square changed between black and white at random times, about 100 times per run. The time counts from that change in the app until
macOS on the iMac says that the picture is shown. The iMac's screen then still takes up to 16.7 ms to draw from top to bottom.

| Setup | Still screen, median | Every pixel moves, median |
|---|---|---|
| As installed: 60 Hz, vsync on | 34, 36 and 36 ms | 45 and 44 ms |
| Virtual display at 120 Hz | 29 ms | 46 ms |
| Vsync off on the iMac | 28 ms | 32 ms |
| Both | 20 and 21 ms | 25 and 28 ms |

- **Decision, December 30, 2026: neither change is used.** Vsync stays on, because tearing would hurt the picture. The virtual display stays at 60 Hz.
- **120 Hz works at this size on the M1 Pro.** macOS captured 117 frames a second, and delivers each about 7 ms before its display time instead of 15.
- **Vsync off:** on a still screen, a draw is shown after a steady 4.9 ms, not after 4 to 20 ms. In full motion, 60 fps were shown.
  **Not checked: how visible the tearing is,** and the delay with a camera.
- **Drawing late, 2.5 to 7 ms before the refresh, didn't help.** On a still screen, a draw 4 ms before the refresh always missed it.
  Drawing at every refresh to keep the iMac busy made it worse: each draw took more than a refresh.
- **The virtual display can't be aligned with the iMac's refresh.** Near 60 and 120 Hz, macOS ties it to a clock with steps of 4.17 ms. Changing the
  rate for a moment moves it only by such steps, and stops the picture for about 0.3 seconds.
- **Not measured:** motion in a part of the screen with both changes, content drawn at 120 fps with vsync off, and battery use.

## Targets of the design

As of December 29, 2026, on the MacBook Pro. **Nothing has been tried on the Mac mini.** The details are in the sections above.

| Check | Measured | Result |
|---|---|---|
| Sharpness at 2560 x 1440 | The iMac logs `1:1` | PASS. The line pattern was not judged by eye |
| Still picture | 55 `match`, 0 `MISMATCH` in 60 seconds, and only `match` in later runs | PASS at 2560 x 1440. Not checked at other sizes |
| Normal desktop work, 55 fps | 58.5 fps on average, no second below 55 | PASS |
| Full-screen motion, 55 fps | 58.4 fps on average, no second below 55 | PASS |
| Delay under 30 ms | Median 15 to 20 ms. 1 of 58 seconds had a median of 30.9 ms, and single frames took up to 52 ms | PASS for the median, not for every frame |
| GPU use below DisplayBridge | Power and active time more than a quarter lower while still and scrolling | PASS, with an earlier build |
| Reconnect under 5 seconds, 20 times | 2 seconds after the one cable pull that was timed | OPEN: not repeated 20 times |
| Long run of 8 hours | | OPEN |
| Unified brightness settles in 2 seconds | About 0.9 seconds after connecting | PASS |
| Brightness keys within 0.2 seconds | They work, not timed | OPEN |
| Brightness afterwards | Back after a disconnect, a pulled cable and a crash | PASS |
| Trackpad, nothing lost | 0 missing, 0 out of order | PASS |
| Trackpad delay under 3 ms, 8 ms for 99% | 1.1 to 1.3 ms, 3.8 to 4.6 ms for 99% | PASS |
| Trackpad evenness under 2 ms for 99% | 1.7 to 1.8 ms, but 3.8 ms while a video plays | FAIL during a video. Accepted, because Tuan saw a smooth pointer |
| Trackpad on screen, skipped refreshes | | OPEN |
| Trackpad by feel | Tuan found moving and scrolling smooth | PASS |
| Control back within half a second, 20 times | Within half a second for the one timed cable pull. A frozen app takes 3 to 3.4 seconds | OPEN: not repeated 20 times |
| Sizes in System Settings | All five are offered, and the MacBook's own size stayed | PASS |
| Changing the size within 1 second, 20 times | Works by hand, not timed | OPEN |
| Speed at other sizes | | OPEN |

## Same light on both screens, December 30, 2026

Tuan found the iMac too bright with **Unify brightness** on. Both sliders were at 0.5625, read with `corebrightnessdiag`.

- **MacBook:** 164 nits, as macOS reports it. Its light rises slowly at first: 0.25 gives 18 nits, 0.5 gives 140 and 1 gives 500.
- **iMac:** macOS reports no nits. Its linear brightness is the same number as its slider, so 0.5625 should be about 281 of 500 nits. This is worked out, not measured with a light meter.
- **Same light:** the iMac's slider at about 0.33. Tuan tried 5 of 16 steps (0.3125) by hand beside the MacBook, and it looked right.

## Cable speed and performance rows, December 30, 2026

Both apps from `d1af427`, then `Lendlight.app` from `ca59bb5`, over the Thunderbolt cable, with the MacBook on its charger. `linktest run --seconds 8` gave 22.15 Gbit/s to the iMac and 18.77 back.

| Virtual display | Cable speed in the app | From "connected" until the display is ready |
|---|---|---|
| Off | 22 Gbit/s, one connection | |
| Created during the test (`d1af427`) | 9.2, 12, 13, 13, 14 and 15 Gbit/s | Median 0.52 s, 0.46 to 0.65 s |
| Created after the test (`ca59bb5`) | 22, 22, 22, 22, 21 and 21 Gbit/s | Median 0.78 s, 0.73 to 0.87 s |

- **Cause of the low numbers:** creating the virtual display disturbs the test. So the picture now starts only after it.
- **Time:** the test takes 0.3 s in each connection, and the display is ready about 0.3 s later than with the first order. The time until the first frame was not measured without any test.
- **Rows:** Tuan saw all four, changing once a second.
- **Disconnecting the display** kept the connection and started no new test, by the log. **After a cable pull,** the Mac connected again by itself and measured again.
- **Over loopback on the MacBook:** a new app works with the one before it, on either side. Five times, `Lendlight` was quit soon after connecting, and the other side got the goodbye each time. The speed there was 3.9 to 12 Gbit/s, which says nothing about a cable.
- **Not tested:** sleep and wake with the rows, VoiceOver, and whether full-screen motion stutters. Whether the lower three rows leave at a disconnect was not confirmed on the screen.

## What an update keeps, a throwaway test, December 30, 2026

A small test app with its own bundle ID, Sparkle 2.11.2, the hardened runtime, the entitlement `disable-library-validation` and a self-signed certificate. Sparkle replaced version 1 by version 2 from a local feed. After that, a build without Sparkle but with the same certificate replaced it by hand. One run on each Mac: the MacBook with macOS 27.0.1, and the iMac with macOS 15.8.3.

| | MacBook | iMac |
|---|---|---|
| Screen Recording | kept | not tested, not needed there |
| Accessibility | kept | kept |
| Local Network | kept, no question | kept, no question |
| Open at login | still on | still on |
| A file with mode 600 in Application Support | not tested | readable, no question |
| **Keychain item** | **macOS asks for the password** | **macOS asks for the password** |

- The first five rows hold for both replacements. The Keychain question came after both on the MacBook. On the iMac, it was seen after Sparkle's update, and the item was deleted before the second replacement.
- **Why the Keychain asks:** the access list of the item names the bundle ID and the certificate, and that fits. But its partition list holds `cdhash:` and the hash of the build that made the item, because the app has no Team ID. So the keys move into a file.
- `codesign` accepts the self-signed certificate without a trust setting, and no password was needed to sign.
- On both Macs, `launchd` had started version 1, and Sparkle opened version 2 itself. `launchd` doesn't watch that copy.
- **Not tested:** a restart or a new login after the update, a second update, and other versions of macOS.

## Updates of the two apps, December 30, 2026

Test releases with the certificate "Lendlight Releases", from a feed on each Mac itself (`scripts/release.sh --test-feed`). MacBook with macOS 27.0.1, iMac with macOS 15.8.3.

- **Moving from an older build:** the keys went from the Keychain into files with mode 600, the Keychain items were gone, and the picture came back without a new question on the iMac. The folder is left out of Time Machine backups.
- **A zip with one changed byte** was refused on both Macs. Both windows said "The update couldn't be installed.", and the old version kept running.
- **With the picture on,** both had the update ready within a second of connecting, and hadn't installed it 80 seconds later.
- **At a quiet moment:** the iMac installed it 62 seconds after the Mac was gone, and 60 seconds after a later goodbye. The MacBook waited while its window was open, and installed it by itself later. Both opened again without a window, and Tuan saw no question about permissions.
- **When the MacBook's app quit,** the update was installed within 8 seconds, and the app stayed closed.
- **launchd and the iMac's app:** after an update with the same certificate, launchd refused to start the new build (`EX_CONFIG`, "needs LWCR update"), and didn't recover in several minutes. Registering again works only once launchd has tried again after 10 seconds. Taking the registration back every 5 seconds failed 8 times in a row. With 25 seconds in between, the second registration worked, 36 seconds after the update.
- **The everyday case on the iMac:** launchd had started the app, it installed the update after 60 quiet seconds, and launchd accepted the new build 36 seconds later.
- **An update installed when the iMac's app quit:** launchd refused the new build in the same login session (`OS_REASON_CODESIGNING`, then `EX_CONFIG`). After a restart of the iMac and a login, launchd started it without any help.
- **Own builds on both Macs,** signed with the same certificate: they connected without a new question, control was ready, and Sparkle's last check stayed empty. The only TCP connection of each app was the one between the Macs.
- **What makes the iMac wait:** a connected Mac while **Keep this iMac unlocked while a Mac is connected** is on, and an open window. Both held the update back for as long as they lasted.
- **Not tested:** **Update Now** with the picture on, turning **Open at login** off while an update waits or on after an update, the menu line after 7 days, an old version on one Mac with a new one on the other, and the real feed on GitHub.

## The window at the start, December 30, 2026

Debug builds of `501c74c`, on the MacBook with macOS 27.0.1 and the iMac with macOS 15.8.3. The list of windows from macOS showed whether the app's window was open, 4 seconds after each start on the iMac.

| Start | Window on the MacBook | Window on the iMac |
|---|---|---|
| Opened by the user | open | open |
| Login, simulated | closed | closed |
| Opened again while it runs in the menu bar | open | open |
| After an update without a window, simulated | closed | closed |
| The next start by the user | open | open |

- For the login, the MacBook's app got the login event of macOS, and the iMac's app got the variable that its launchd agent sets.
- `scripts/deploy-receiver.sh` copied the debug app to the iMac, and its signature was valid there.
- **Not tested:** a real login, a restart after a crash, and an update with the window open.

## A slow speed test, not explained, December 30, 2026

Lendlight 0.10.0 showed 8.6 Gbit/s in place of 22, with the release apps from GitHub on both Macs.

- **Which connections:** every one from 22:27 to 22:33, by the bytes that macOS logs for each connection (333 MB for a test, in place of about 800). The Mac's app was started three times in that time, and the cable was pulled once. The iMac's app was the same run throughout, its first after the download.
- **The cable** gave 21.5 to 22 Gbit/s with `linktest` during that time.
- **After the iMac's app was restarted,** 17 of 17 tests gave 21 to 22 Gbit/s: with the windows open or closed on either Mac, and with the iMac's app idle for 5, 25 and 70 seconds before.
- **Not the cause:** the windows, the quarantine mark of the download, and App Nap, which macOS never turned on for that run.
- **Since then,** both apps write each speed test into the log of macOS. Over loopback with debug builds, the iMac's side worked for 47 of 301 ms, with 45 ms of CPU time.
- **Not known:** the cause, and whether the picture was slower too.
