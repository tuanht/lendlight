# Performance in the main window

Written on December 30, 2026. Tuan approved it the same day.

## Why

Tuan wants to see real-time performance information in the main window. The app already measures most of it, but only writes it to the log.

**What Tuan decided:**

- The main window shows real-time performance, including the latency.
- The speed of the cable may be a fixed value, measured when the Mac connects.
- That speed comes from a short test over the cable, not from the link speed that macOS reports.

Everything else here is a proposal.

## What it does

`Lendlight.app` shows four rows in the section of the connected iMac:

```
iMac                                [Disconnect display]
Connected · 2560 × 1440                        [Forget…]
────────────────────────────────────────────────────────
Cable speed                                    22 Gbit/s
Picture delay                                      17 ms
Frame rate                                        60 fps
Data sent                                   3,200 Mbit/s
```

| Row | Value | When there is none |
|---|---|---|
| Cable speed | The result of the test for this connection, towards the iMac. Whole Gbit/s from 10, one decimal below | "Measuring…" during the test, "–" if it failed or was skipped, "Update Lendlight Display" if the iMac's app doesn't know the test |
| Picture delay | Median of the last second, from the time at which macOS shows a frame on the virtual screen until the iMac shows it. Whole ms | "–" in a second without a confirmed frame |
| Frame rate | `ack` messages in the last second, which is close to what the iMac really showed. One `ack` can cover several frames, and those that a newer one replaced don't count | 0 fps on a still screen |
| Data sent | Bytes of the frames sent in the last second, in whole Mbit/s | 0 Mbit/s on a still screen |

- **Cable speed** shows while the iMac is connected, also with the display off. It goes away when the connection ends.
- **The other three** show only while a picture is sent. They go away when the display is disconnected, sleeps or fails.
- **Updates:** once a second. A closed window does no work for this.
- **VoiceOver** reads each row as one element, name and value. It announces no changes, because they come every second.

## Goals

- The numbers are the ones that the app really measures. The log and the window agree, so the log prints the shown rate beside the sent one.
- The picture starts at most about 0.5 seconds later on a fast cable.
- An older version of either app still works with a new one.

**Not goals:** graphs, history, numbers in the menu or the menu bar, the same rows in Lendlight Display, the speed from the iMac to the Mac, the delay of the cable alone, and a button to test again.

**It has failed if** the test ends a connection that would work without it, the picture stutters because of the numbers, or a number stays on the screen after it is no longer true.

## Approaches

| Approach | Gain | Cost |
|---|---|---|
| **Short speed test at each connection (chosen by Tuan)** | The real usable speed, on any cable | The picture starts later, and the protocol and both apps change |
| Read the link speed from macOS | Instant, and only the Mac's app changes | Shows 40 Gbit/s, which Lendlight can't reach. The property is undocumented |
| Estimate it from the normal picture | No extra traffic | Usually too low, because the picture rarely fills the cable |

## The speed test

It runs over the existing connection, at every connection and not only the first, because the cable may have been changed.

**Order**

1. After `allowed`, the iMac sends its features as today, with a new key `speedTest`.
2. The Mac holds back its first `mode`, and everything after it, until the test is over. It waits at most 0.25 seconds for the features. If they come later, or without `speedTest`, there is no test in this connection, and the `mode` goes out at once.
3. The Mac sends `speedTest` messages of 1 MiB for 0.3 seconds, with at most 8 unanswered.
4. The iMac throws the content away and answers each with an empty `speedTest` message, as soon as it has read it.
5. The Mac waits for the remaining answers, and then sends what it held back.

**Result:** the bytes of all messages after the first, divided by the time from the first answer to the last. This leaves out the start, while TCP speeds up. It needs at least two answers. Added during the final review: there is no result either when less than 0.05 s lie between the first answer and the last, because such answers would give a speed far above the cable's.

**Limit:** after 1 second in total, the Mac sends no more test data and releases what it held back, with the result so far. Answers that still arrive are ignored. The usual 3 seconds of silence still decide whether the connection is lost.

**The picture starts only after the test.** Until then, the Mac neither creates the virtual display nor starts the capture. A virtual display that is still there from the connection before stays. Changed on December 30, 2026: at first, the Mac created the display during the test, to save time. On the real Macs, the test then gave only 9.2 to 15 Gbit/s in six connections, but 22 with the display off, and `linktest` gave 22.15. With this order it gave 21 to 22 in six connections with the display on. The price: the display is ready about 0.3 seconds later than before.

**The number** can be below the 22 Gbit/s of `linktest`, because it includes the work of the app's own connection. That is intended: it is what the picture can use.

## Protocol

- New message type 14, `speedTest`. From the sender: 1 to 1,048,576 bytes with any content. From the receiver: empty.
- New key `speedTest` in the features of the receiver. A missing key means `false`.
- The sender sends it only to a receiver with that feature, only after `allowed` and before its first `mode`. At another time, or with a wrong size, it closes the connection.
- An answer without a test message before it closes the connection.
- The version stays 1. An older sender ignores the key and never tests. An older receiver doesn't have it and is never tested.

## Where it goes

- **CableCore:** a type that decides about the test (when to begin, send, stop and release, and the result), with the time passed in, and a type for the numbers of one second with their text. Both with tests. The message type and the feature go there too.
- **`SenderChannel`** runs the test and reports the state of the cable speed.
- **`StreamSender`** already collects the delay and the bytes in `everySecond`. It also counts `ack` messages, and passes the numbers on.
- **`SenderPicture` and `SenderRun`** hand them to `SenderModel` apart from `Status`. `Status` changes rebuild the menu and are checked for VoiceOver, which must not happen every second.
- **`SenderView`** gets the rows, in the style of the others.
- **`StreamReceiver`** answers the test. The test must not reach the code that handles pictures.

## Check

- Unit tests in CableCore: a normal test, an older iMac, late features, a slow cable, a stall, a connection that ends during the test, wrong messages, and the texts of all rows.
- `--loopback` for the whole path on one Mac.
- On the real Macs, with Tuan's OK for installing: compare the speed with `linktest`, measure how much later the picture starts, and compare the rows with the log. The results go to `docs/measurements.md`.

## Other documents

- `docs/PROTOCOL.md`: the message, the feature and the order after `allowed`.
- `docs/architecture.md`: the new files and the test.
- [The UI design](2026-12-28-lendlight-ui-design.md) lists statistics as not a goal. That line changes and links here.

## Left to the builder

Names of types, how the held-back messages are kept, which queue answers on the iMac, and the exact spacing of the rows.
