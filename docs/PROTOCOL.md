# Lendlight protocol

The sender and the receiver exchange messages over one byte stream, in both directions.
Every integer is little-endian. Nothing here depends on an Apple-only encoding.

The sender is the Mac that sends its picture, and the receiver is the iMac that shows it.

## Finding the receiver

The receiver listens on direct cables only, on any free port, and announces the Bonjour service
`_lendlight._tcp` there, never on Wi-Fi. Its TXT record has three fields:

| Field   | Value                                                                                  |
|---------|----------------------------------------------------------------------------------------|
| `v`     | `1`, the version of this protocol                                                      |
| `id`    | The first 16 hex digits, in lower case, of the SHA-256 of the receiver's 32-byte key   |
| `state` | `ready`, or `busy` while a sender is connected or the user is asked about one          |

Anybody on the cable can announce anything. The `id` only tells receivers apart, and the handshake shows who
it is. A sender ignores an entry with another form of `id` or `state`, but not one with another `v`.
Bonjour can list a receiver for a while after it is gone, so a sender tries the other entries too. Of several entries
with the same `id`, it takes a `ready` one.

## Message

A message is an 8-byte header followed by the payload. Messages follow each other with no gap,
and one message may arrive split across any number of reads.

| Offset | Size | Field    | Value                                                        |
|--------|------|----------|--------------------------------------------------------------|
| 0      | 4    | length   | Unsigned 32-bit count of payload bytes, without the header   |
| 4      | 1    | type     | One of the message types below                               |
| 5      | 3    | reserved | Written as zero                                              |
| 8      | length | payload | Depends on the type                                         |

## Limits

- The largest payload is 67108864 bytes (64 MiB).
- Until the `decision` is `allowed`, the largest payload is 4096 bytes (4 KiB), in both directions.
- A payload of exactly the limit is allowed.
- A frame can be one message, so the 64 MiB also limit a frame. A 5120 x 2880 picture in BGR24 with
  every tile stored raw needs 44265628 bytes.

Each side judges the header alone, before it reserves memory for the payload.
It closes the connection when the length is above the limit, the type is unknown, or a reserved byte is not zero.
It does not try to find the next message in the stream.

## Message types

| Number | Name            | Purpose                                        |
|--------|-----------------|------------------------------------------------|
| 1      | hello           | Opens the handshake                            |
| 2      | welcome         | Answers hello                                  |
| 3      | proof           | Proves who a side is                           |
| 4      | decision        | Says whether the connection is approved        |
| 5      | frame           | Carries one video frame, or a part of one      |
| 6      | ack             | Confirms that a frame was shown                |
| 7      | heartbeat       | Shows that the other side is still there       |
| 8      | requestKeyframe | Asks for a frame that needs no earlier frame   |
| 9      | status          | Reports the state of a side                    |
| 10     | goodbye         | Announces that a side leaves on purpose        |
| 11     | brightness      | Changes the brightness of the display          |
| 12     | mode            | Changes the display mode                       |
| 13     | input           | Carries an input event                         |
| 14     | speedTest       | Measures the speed of the cable                |

The layouts of the first four, and of `frame`, `ack`, `status`, `brightness`, `mode` and `input`, are below. `heartbeat` and
`goodbye` have no payload. [`speedTest`](#speed-test) has a section of its own. The payload of `requestKeyframe` is not defined yet.

## Staying connected

- From `allowed` on, each side sends a `heartbeat` every second. A side may leave it out while other messages of its own
  are on their way.
- Each side closes the connection after 3 seconds in which no byte arrived. The time in which it reads nothing itself, because
  it still works on earlier messages, doesn't count.
- `goodbye` means that a side leaves on purpose: its app quits, or its user disconnected. The other side then closes the
  connection. It need not wait for the 3 seconds, and nothing has to stay as it is for a quick return.
- However a connection ended, also after `goodbye`, the sender tries again: after 0.5, 1 and 2 seconds, and then every
  5 seconds. It doesn't after its user disconnected the display, or after a [refusal](#handshake).

## Handshake

It shows both sides who the other one is, and the receiver lets only senders in that its user allowed.
The payloads are JSON objects in UTF-8. Writers sort the keys; readers accept any order and ignore keys they
don't know. Bytes are Base64 strings with padding.

| Step | From     | Message    | Content                                                            |
|------|----------|------------|--------------------------------------------------------------------|
| 1    | sender   | `hello`    | `version`, `name`, `key`, `nonce`, `exchange`, `mayAsk`            |
| 2    | receiver | `welcome`  | `version`, `name`, `key`, `nonce`, `exchange`, `width`, `height`   |
| 3    | receiver | `proof`    | `signature`, sent directly after the `welcome`                     |
| 4    | sender   | `proof`    | `signature`, sent only after the receiver's proof was right        |
| 5    | receiver | `decision` | `result`                                                           |

| Field             | Value                                                                                   |
|-------------------|-----------------------------------------------------------------------------------------|
| `version`         | The number 1                                                                            |
| `name`            | The name of the computer. The other side removes control characters before it shows it  |
| `key`             | The side's Ed25519 public key, 32 bytes. It stays the same                              |
| `nonce`           | 32 random bytes, new for each connection                                                |
| `exchange`        | An X25519 public key, 32 bytes, new for each connection                                 |
| `mayAsk`          | `true` only when the user of the sender has just clicked to connect. Missing means `false` |
| `width`, `height` | The receiver's screen in pixels, each 1 to 16384                                        |
| `signature`       | The Ed25519 signature below, 64 bytes                                                   |
| `result`          | `allowed`, `waiting`, or a reason for a refusal                                         |

Each side signs these bytes with its `key`, one after the other with no gap:

```
"lendlight-1", then "sender" or "receiver" for the side that signs,
sender's nonce, receiver's nonce, sender's key, receiver's key, sender's exchange, receiver's exchange
```

The receiver checks the sender's proof first, and then decides:

1. Another sender is connected or being asked about: `busy`.
2. The user allowed this key before: `allowed`.
3. An unknown key with `mayAsk`: `waiting`, and it asks its user. The click gives `allowed` or `declined`.
4. An unknown key without `mayAsk`: `unknown`. It shows nothing to its user.

| Reason         | Meaning                                    | What the sender does, once the receiver has proved its key |
|----------------|--------------------------------------------|-------------------------------------------------------|
| `busy`         | Another sender has the screen              | Waits until the receiver announces `ready`            |
| `declined`     | The user didn't allow it                   | Waits for a click of its user                         |
| `unknown`      | The key isn't allowed, and nobody clicked  | Removes this receiver from its approved ones, waits for a click |
| `badSignature` | The proof is wrong                         | Waits for a click                                     |
| `version`      | `version` is not 1                         | Waits for a click                                     |

After a refusal, both sides close the connection. After `allowed`, the sender sends a [`mode`](#mode-payload)
as soon as it knows whether it has a picture and the [speed test](#speed-test), if there is one, is over.

- Anybody can announce the `id` of another receiver. So a refusal without the receiver's proof, or with a wrong proof, only
  counts as a failed try, and the sender tries again.
- For 5 seconds after its user declined a key, the receiver answers the same key with `declined` without asking.
- The sender takes no `decision` before the receiver's proof, except `version`: a receiver that doesn't
  know the version can't answer with a `welcome`. It looks at `version` before any other field.
- The sender closes the connection without a proof of its own when the receiver proves another key than the
  one its announced `id` stands for.
- A sender that isn't allowed to ask gets no `waiting`. It closes the connection when a receiver allows it that its own user
  has neither approved nor just clicked.
- The sender saves the receiver's key after `allowed`, and the receiver saves the sender's when its user allows it.
- When the connection ends while the receiver asks, the question disappears and nothing is saved.
- Each side closes the connection when the handshake takes longer than 5 seconds. The time after `waiting` doesn't count.
- A message out of order, one that is not such an object, or a field of the wrong type or length closes the connection.

### Session keys

Both sides derive two 32-byte keys with HKDF-SHA256. The input is the X25519 shared secret of the two `exchange`
keys, and the salt is the sender's nonce followed by the receiver's. The info is `lendlight-1 to receiver` for what the
sender sends, and `lendlight-1 to sender` for the other direction. A shared secret of only zeros closes the
connection. Only [`input`](#input-payload) messages are encrypted with these keys.

## Speed test

The sender measures how fast the cable carries bytes to the receiver. It does that only with a receiver that has reported the
[feature](#kind-3-features-of-the-receiver) `speedTest`, because an older one closes the connection at this type.

| From     | Payload                                 |
|----------|-----------------------------------------|
| sender   | 1 to 1048576 bytes (1 MiB), any content |
| receiver | Empty                                   |

- The sender sends it only after `allowed` and before its first `mode`.
- The receiver throws the content away and answers each message with an empty one, as soon as it has read it.
- The receiver closes the connection at a test message of another size, or after the sender's first `mode`.
- The sender closes the connection at an answer that has no test message before it, or that has a payload.

## Frame payload

One `frame` message carries the tiles of a picture that changed since the frame before,
or every tile. The receiver writes them over its own picture and keeps the rest.
A frame may also be split into several messages, see [Frames in parts](#frames-in-parts).

| Offset | Size      | Field        | Value                                                    |
|--------|-----------|--------------|----------------------------------------------------------|
| 0      | 4         | frame number | Unsigned 32-bit, above the one of the frame before       |
| 4      | 1         | pixel format | 0 = BGR24, 1 = NV12 full range, BT.709 matrix            |
| 5      | 1         | flags        | 1 = keyframe, 2 = more parts follow, 3 = both; otherwise 0 |
| 6      | 2         | tile size    | 64                                                       |
| 8      | 4         | width        | Picture width in pixels, 1 to 16384                      |
| 12     | 4         | height       | Picture height in pixels, 1 to 16384                     |
| 16     | 4         | tile count   | Number of tiles in this message, may be 0                |
| 20     | 8         | capture time | Nanoseconds, on the sender's own clock                   |
| 28     | 8 each    | tile table   | Per tile: index (`UInt32`), then stored size (`UInt32`)  |
| then   |           | tile bytes   | The tiles' stored bytes, in table order, with no gap     |

The payload ends with the last tile byte.

A keyframe holds every tile of the picture, so it needs no earlier frame.

Frame numbers only have to rise. The receiver accepts gaps between them, and a gap doesn't mean that a frame is missing.

### Size of the picture

The width and height can change during a connection, but only with a keyframe. All frames after it have its size, until the
next keyframe that changes it. That needs no new `mode`, and the frame numbers go on.

- The picture is never wider or higher than the receiver's screen, whose pixels are in the `welcome`. A sender whose
  display has more pixels shrinks the picture before it sends it, keeping the shape. It never enlarges one.
- The receiver keeps showing the old picture until the keyframe is complete.
- It draws the new one as large as it fits, in the middle of the screen, with black around it. A picture with exactly the
  pixels of the screen is drawn pixel for pixel.
- Frames of the old size that are still under way are confirmed as usual, or by the `ack` for a newer frame. So right after a
  change, up to twice the sender's limit can be unconfirmed.

A sender may change the size of its display without a keyframe when the size of the picture stays. This one sends 5120 x 2880
for a display of 5120 x 2880, 5760 x 3240 and 6400 x 3600 pixels.

### Frames in parts

A sender may split a frame into several `frame` messages. The receiver can then decode the first tiles
while the next ones are still on their way, which saves several milliseconds for a whole picture.

- All parts repeat the same frame number, pixel format, keyframe flag, width, height and capture time.
- All but the last one have the flag 2. The last one doesn't, and ends the frame.
- Tile indexes go on ascending from one part to the next.
- A part with the flag 2 holds at least one tile. The last one may be empty, because a sender may find
  out only at the end that no other tile changed.
- No other frame starts before the last part.

The receiver changes its picture only after the last part, and sends one `ack` for the whole frame.
This sender puts up to 240 tiles into a part.

### Tile grid

The picture is cut into 64 x 64 pixel tiles from the top left corner.
There are `ceil(width / 64)` columns and `ceil(height / 64)` rows.
A tile's index is `row * columns + column`, both counted from 0.
Tiles in the last column or row are clipped to the picture, so they can be narrower or shorter.

The table lists tiles in ascending index order, each index at most once.

### Tile data

The raw bytes of a tile hold only its own clipped `w` x `h` pixels, rows top to bottom, with no padding.

- BGR24: each pixel is blue, green, red, left to right. The raw size is `w * h * 3`.
  There is no alpha; the receiver treats every pixel as opaque.
- NV12: `w * h` luma bytes, then `ceil(h / 2)` rows of `ceil(w / 2)` Cb, Cr byte pairs.
  The raw size is `w * h + 2 * ceil(w / 2) * ceil(h / 2)`. The next section says what they mean.

Each tile is stored on its own, in one of two ways, told apart by its stored size:

- Stored size equal to the raw size: the raw bytes.
- Stored size below the raw size: one LZ4 block holding the raw bytes. This is the plain LZ4
  block format (`LZ4_compress_default` in liblz4), with no frame header, size prefix or checksum.
  It must decompress to exactly the raw size.

A stored size of 0 or above the raw size is not allowed.
A sender uses the LZ4 block only when it saves at least 10% of the raw size.

This sender stores NV12 tiles always raw, because video rarely compresses. A receiver has to read both.

### NV12 colors

Each 2 x 2 pixels share one Cb, Cr pair. Tiles start at multiples of 64, so the pixels of a pair always
lie in one tile. In a tile with an odd width or height, which only the right and bottom edge of the
picture can have, the last pair covers the one column or row that is left. A tile of 3 x 3 pixels has 9 luma
bytes and 2 x 2 pairs, together 17 bytes.

**Range:** full. Y goes from 0 (black) to 255 (white). Cb and Cr go from 0 to 255, and 128 means no color.

**Matrix:** BT.709. With R, G, B and Y from 0 to 255:

```
Y  = 0.2126 R + 0.7152 G + 0.0722 B
Cb = (B - Y) / 1.8556 + 128
Cr = (R - Y) / 1.5748 + 128

R = Y                         + 1.5748 (Cr - 128)
G = Y - 0.1873 (Cb - 128)     - 0.4681 (Cr - 128)
B = Y + 1.8556 (Cb - 128)
```

Results are rounded and limited to 0 to 255. R, G and B are the same values as in BGR24. The matrix is only
a way to write them, so it doesn't change their color space.

**Place of the chroma samples:** "left", as is usual for 4:2:0 video. Horizontally, a sample lies exactly on the
left column of its two, and vertically in the middle between its two rows. So for the pair of the pixels
(2i, 2j) to (2i + 1, 2j + 1), take the mean of the colors of (2i, 2j) and (2i, 2j + 1).

The receiver interpolates between the samples at these places. It never uses samples of another tile, because
that one can be older or in the other format. At the edge of a tile, the nearest sample of the tile counts.

### Changing the format

Every frame names its own format, and the sender may change it with any frame. That needs no keyframe:
the receiver keeps each tile as it was last sent, so its picture can hold tiles of both formats.

This sender uses NV12 while more changes than the link can carry in BGR24. When it returns to BGR24, it sends
the tiles again that it had last sent in NV12.

### Rejected frames

The receiver rejects a frame that breaks any rule above: a truncated payload or one with bytes left over,
an unknown pixel format, flags above 3, a tile size other than 64,
a width or height outside 1 to 16384, a tile count above the number of tiles in the grid,
an index outside the grid, out of order or repeated, a stored size of 0 or above the raw size,
a keyframe that does not hold every tile, parts that do not fit together, or an LZ4 block that does not decompress to the raw size.

It also rejects a first frame that is not a keyframe, a frame number that is not above the one before,
a picture that is wider or higher than its screen, and another size than in the frame before without a keyframe.
Receivers from before sizes could change accept only 5120 x 2880, and close the connection on any other.

On a rejected frame the receiver changes nothing in its picture and closes the connection. That is also so when
only the last part of a frame is bad.

## Mode payload

A JSON object in UTF-8 with the key `kind`. Only `state` has another one. Readers ignore keys they don't know.

| `kind`        | From     | Meaning                                                                      |
|---------------|----------|------------------------------------------------------------------------------|
| `display`     | sender   | The picture follows, starting with a keyframe                                |
| `idle`        | sender   | No picture. The receiver shows its own desktop, and the connection stays     |
| `input`       | sender   | No picture. The sender's keyboard and trackpad want to control the receiver  |
| `state`       | receiver | Its answer to `input`, in the key `input`. See [below](#input-mode)          |
| `showDisplay` | receiver | Its user wants to see the picture. The sender does as if its own user had clicked to connect |
| `hideDisplay` | receiver | Its user wants the receiver's own desktop. The sender does as if its own user had disconnected the display |

- After `allowed`, the sender may need a few seconds to prepare its display. Until its first `mode`, which is `display` or
  `idle`, it sends no `frame` and no `status`, but it already sends `heartbeat`, and `speedTest` for the
  [speed test](#speed-test). It sends `frame` only after `display` and before the next `idle`.
- The receiver shows the picture once the first keyframe after `display` is complete, and hides it at `idle`.
- After `hideDisplay`, the receiver hides the picture at once and drops the frames that still arrive, without an `ack`. The
  sender then sends `idle`, or closes the connection and doesn't connect again until its user clicks. A `display` that was
  sent before that shows nothing, unless the receiver's user has asked for the picture again.
- After `idle`, an `ack` for an earlier frame can still arrive.
- The sender may send `display` again without an `idle` in between. The picture then starts again.
- Another `kind`, one that comes from the wrong side, a payload above 4096 bytes, a `frame` at the wrong time, or a
  `status` of the sender before its first `mode` closes the connection.

### Input mode

The sender sends `input` only to a receiver that has reported the [feature](#kind-3-features-of-the-receiver) `input`, and only
after `idle`. For the picture, it is the same as `idle`. The sender leaves it with `idle` or `display`.

The receiver answers with `{"input":"ready","kind":"state"}`, or with another value of `input`. It sends a new one when that changes:

| `input`        | Meaning                                                                             |
|----------------|-------------------------------------------------------------------------------------|
| `ready`        | The sender may begin                                                                |
| `asking`       | The receiver's user is being asked. Another `state` follows                         |
| `refused`      | The receiver's user has not allowed control by this sender                          |
| `stopped`      | The receiver's user ended control, and no longer allows it                          |
| `noPermission` | The receiver's system doesn't let the app play input                                |

- The approval of a sender for the display doesn't include control. The receiver keeps the answer for that apart, for each key.
- The receiver asks its user once, at the first `input` of a sender. The question leaves the screen when the sender leaves `input`
  or the connection ends, and then nothing is saved. This receiver waits 5 seconds from one question to the next. After a no,
  and after `stopped`, it asks no more: only its user can allow it again, in the receiver's window.
- `state` can change at any time without another `mode`, for example to `ready` when the user allows control or gives the
  permission later.
- After any answer but `ready`, the sender sends no input until the next `ready`.
- A `state` can cross with another `mode` of the sender, which then ignores it. A `state` in a connection in which the sender
  never sent `input`, or with another value, closes the connection.

## Order of frames

Each connection starts with a keyframe after its first `display`, and so does the picture after each later one. The frame
numbers of a connection start at 1 and rise by 1, also across `idle`.

The sender chooses a small limit for the frames under way, that is, sent and not yet confirmed.
This one uses 3. A receiver has to cope with up to 6. It may read later frames only when it is ready
for them, but it must not need more frames before it confirms the ones it has. What changes
meanwhile is collected and goes out as one frame after the next `ack`, with the newest pixels.
So a sender never queues old frames.

## Ack payload

| Offset | Size | Field        | Value           |
|--------|------|--------------|-----------------|
| 0      | 4    | frame number | Unsigned 32-bit |

The receiver sends it when the frame was shown on its screen, not when it arrived.
It also confirms every frame before that one, because a newer frame can replace an older one
before the screen shows it.

A receiver that cannot show a frame, for example because its screen is off, confirms it anyway,
half a second after decoding it. That takes up to 2 seconds when the system also holds back the drawing.
A sender may take 5 seconds without an `ack` for a frame under way as a lost connection.

## Status payload

The first 4 bytes, a `UInt32`, say what kind of status it is. A side ignores kinds it does not know. A malformed one of a kind
that it knows closes the connection.

### Kind 1: picture checksum

This is a debugging aid, which a sender needs only for tests. It follows directly after the frame it is about.

| Offset | Size | Field        | Value                                 |
|--------|------|--------------|---------------------------------------|
| 0      | 4    | kind         | 1                                     |
| 4      | 4    | frame number | The number of the frame just sent     |
| 8      | 32   | hash         | SHA-256 of the whole picture          |

The hash covers the picture as the receiver should have it after that frame: the raw bytes of every tile,
in ascending index order, each in the format in which it was last sent. The receiver compares it with
its own picture and logs the result. It sends no answer.

### Kind 2: the sender's screen

After the 4 bytes, a JSON object in UTF-8 with one key, `screen`. Readers ignore other keys. The whole payload has at most
4096 bytes. Only the sender sends it: directly after its first `mode`, and then on each change.

| `screen`    | Meaning                                                       | What the receiver does                              |
|-------------|---------------------------------------------------------------|-----------------------------------------------------|
| `active`    | The sender is in use, or there is nothing to tell             | Wakes its screen and keeps it awake                 |
| `locked`    | The sender is locked, and the picture is its lock screen      | The same                                            |
| `asleep`    | The sender's displays sleep. No `frame` follows until they wake | Lets its screen sleep, and sends it to sleep now  |
| `noPicture` | Screen Recording is missing, or the capture failed            | Says so to its user, while the mode is `idle`       |

- All of it holds only between `display` and `idle`, except for `noPicture`. While the receiver shows its own desktop, its screen
  belongs to its own user.
- After its user disconnected the display, the sender reports only `active` and `asleep`. Older senders report only `active`.
- The receiver's user can choose that it stays unlocked while a sender is connected. Then `active` and `locked` keep its screen
  awake in every mode. At `asleep`, it stays on, black in place of the picture and as dark as possible.
- At `asleep`, the connection and the mode stay. The receiver drops the picture 1 second later. After waking, the sender sends `active` or `locked`, then `display` again, and
  the picture starts with a keyframe.
- Only a change from `active` or `locked` to `asleep` sends the receiver's screen to sleep. A connection that starts with
  `asleep` doesn't, because somebody may be using the receiver meanwhile.
- When the receiver shows its own desktop, a new status goes out before `display`, so that a sender that sleeps isn't taken
  for one that falls asleep.
- The receiver sends its screen to sleep at most once in 10 seconds. An `asleep` that would have to wait longer than 2 seconds
  for that only lets the screen sleep by itself.
- Repeated wakes without a sleep between them are limited to one in 10 seconds. A wake after a sleep never waits for that.
- Another value of `screen`, or this kind from the receiver, closes the connection.

### Kind 3: features of the receiver

The receiver sends it right after `allowed`, and again when it changes. It says what the receiver understands beyond the messages that every version knows.

| Offset | Size | Field    | Value                                        |
|--------|------|----------|----------------------------------------------|
| 0      | 4    | kind     | 3                                            |
| 4      | n    | features | A JSON object in UTF-8, at most 4092 bytes   |

- `brightness` is `true` when the receiver takes [`brightness`](#brightness-payload) messages now. It can become `true` later.
  A missing key means `false`, and readers ignore other keys.
- `input` is `true` when the receiver knows the [`mode`](#input-mode) `input`. It says nothing about whether this sender may use it.
- `gestures` is `true` when the receiver plays the [`gesture`](#gestures) events of the input. One with `input` alone reads them, but
  does nothing with them, so the sender sends it none and keeps those gestures for itself.
- `speedTest` is `true` when the receiver answers the [speed test](#speed-test). A missing key means `false`.
- A receiver without this status is an older one. It closes the connection at a message whose payload it doesn't know, so the
  sender sends it none.
- A sender that has none 2 seconds after `allowed` tells its user that the receiver needs an update.

## Brightness payload

A JSON object in UTF-8 of at most 4096 bytes. `kind` says what it is about, and readers ignore keys they don't know. A level is
the position of the system's own brightness slider, from 0 to 1.

| Payload | From | Meaning |
|---------|------|---------|
| `{"byKey":false,"kind":"source","level":0.5}` | sender | The level that gives the receiver's screen as much light as the sender's own. The receiver should follow it. `byKey` is `true` when a brightness key changed it |
| `{"kind":"noSource"}` | sender | There is no level to follow: the user doesn't want it, or the sender has no screen of its own that is on |
| `{"count":1,"fine":false,"kind":"step"}` | sender | A brightness key for the receiver. `count` is 1 or -1. A step is 1/16, or 1/64 when `fine` is `true`. While the receiver follows, `"level":0.33` can say where the step ends, and the receiver goes there instead |
| `{"kind":"changed","level":0.75}` | receiver | The receiver's user set this level on the receiver itself while it follows. The sender sets its own screen to the same light, and its next `source` says so |
| `{"kind":"showSettings"}` | sender | Show the receiver's display settings instead of the picture. The connection and the frames go on |
| `{"kind":"hideSettings"}` | both | Show the picture again. The receiver sends it when its own user clicked to go back |
| `{"automatic":"off","following":"following","kind":"state"}` | receiver | `automatic` is the receiver's own automatic brightness: `on`, `off`, or `unknown` when it can't be read. `following` is `none`, `following`, `failed` when automatic brightness couldn't be turned off, or `paused` when the user turned it on meanwhile |

- The sender sends these only after its first `mode`, and only to a receiver whose [features](#kind-3-features-of-the-receiver)
  have `brightness`. The receiver sends none before the first one from the sender. It answers that one with a `state`, and
  sends another whenever one of the two values changes.
- After each `display`, the sender sends its present `source` or a `noSource`. While following, it sends each new level, at most 20
  a second and always the newest, but none while its screen sleeps. After waking it sends the present one again.
- While following, both screens give the same light, or have the same level if the sender doesn't know its light. After a `step`,
  the sender moves its own screen too, and the `source` that follows settles any difference. The receiver sends `changed` only while `following` is `following`.
- `paused` ends with a `noSource` and a new `source`. The sender answers `paused` with a `noSource`, and sends no `source`, also not
  in later connections, until its user wants to follow again or the receiver's `automatic` is `off`. `failed` ends when the user
  turns automatic brightness off.
- The receiver turns its automatic brightness off only for a `source`, and gives everything back after `idle`, after `hideDisplay`,
  after `goodbye`, and 10 seconds after a lost connection unless the same sender is back by then. Without a `source` or a
  `step`, it changes nothing.
- The receiver shows the picture again by itself when its automatic brightness goes off.
- Another `kind`, a wrong value, a payload from the wrong side, or a message before the first `mode` closes the connection.

## Input payload

An `input` message carries one event of the sender's keyboard or trackpad, or an answer of the receiver. It is encrypted, because it
holds what the user types.

| Offset | Size | Field  | Value                                                                       |
|--------|------|--------|-----------------------------------------------------------------------------|
| 0      | 12   | nonce  | 4 zero bytes, then a `UInt64` that counts the packets of this side from 0   |
| 12     | n    | packet | The packet below, encrypted with ChaCha20-Poly1305                          |
| 12 + n | 16   | tag    | The tag of ChaCha20-Poly1305. No other data is authenticated                |

Each direction has its own [key](#session-keys) and its own counter. The counters go on for the whole connection, also when the mode
changes, because a nonce must never be used twice with the same key. A payload with any other nonce than the next one, or with a
wrong tag, closes the connection.

The packet has at most 256 bytes:

| Offset | Size | Field    | Value                                                          |
|--------|------|----------|----------------------------------------------------------------|
| 0      | 1    | kind     | One of the kinds below                                         |
| 1      | 4    | sequence | A `UInt32` that rises by 1 with each packet of this side       |
| 5      | 8    | time     | Nanoseconds as a `UInt64`, on the clock of the side that sends |
| 13     | n    | fields   | Depends on the kind, with no gaps                              |

| Kind | Name         | From     | Fields                                                                                   |
|------|--------------|----------|------------------------------------------------------------------------------------------|
| 1    | `enter`      | sender   | edge (`UInt8`), position (`Float64`)                                                     |
| 2    | `move`       | sender   | x, y (`Float64`)                                                                         |
| 3    | `button`     | sender   | number (`UInt8`), down (`UInt8`), click count (`UInt8`)                                  |
| 4    | `scroll`     | sender   | lines x, y (`Int32`), points x, y, fixed x, y (`Float64`), continuous, phase, momentum (`UInt8`) |
| 5    | `key`        | sender   | usage (`UInt32`), down (`UInt8`), repeat (`UInt8`)                                       |
| 6    | `releaseAll` | sender   | None                                                                                     |
| 7    | `alive`      | both     | None                                                                                     |
| 8    | `played`     | receiver | sequence (`UInt32`) of the sender's packet                                               |
| 9    | `pushedBack` | receiver | position (`Float64`)                                                                     |
| 10   | `stopped`    | receiver | None                                                                                     |
| 11   | `gesture`    | sender   | gesture, phase (`UInt8`), amount, velocity x, y (`Float64`)                              |

- **Values:** `Float64` is IEEE 754, little-endian. Down, repeat and continuous are 0 or 1. A distance, an amount or a velocity is
  between -1000000 and 1000000, and a position between 0 and 1.
- **Edge:** 0 left, 1 right, 2 top, 3 bottom. It is the edge of the sender's screen, so the pointer comes in at the opposite one.
- **Position:** the place along the edge, from the top or the left. In `enter`, -1 means that the pointer crossed no edge, because control
  began with a shortcut or a menu. The receiver's pointer then stays where it is.
- **Movement:** in points, after the sender's own acceleration. The receiver must not accelerate it again.
- **Button:** 0 left, 1 right, 2 middle, and so on.
- **Scroll:** the fields of a macOS scroll event with the same names. The sender has applied its own setting for the direction.
- **Phase and momentum:** 0 none, 1 may begin, 2 began, 3 changed, 4 ended, 5 cancelled.
- **Usage:** a USB usage code, with the usage page in the upper 16 bits. The receiver ignores one that it doesn't know. Caps Lock is
  a state: down means on.
- **Gesture:** 0 magnify, 1 rotate, 2 smart magnify, 3 swipe sideways, 4 swipe up or down, 5 spread. See [below](#gestures).

A packet that breaks a rule, or comes from the wrong side, closes the connection. So does an `input` message before the first `ready`
of the connection. A receiver may also close it when thousands of packets wait to be played. This one does at 2000.

### Gestures

The sender sends a gesture only to a receiver whose [features](#kind-3-features-of-the-receiver) have `gestures`. Which ones it sends is
its own choice, and at present it sends all of them.

| Gesture | Amount |
|---------|--------|
| 0 magnify | What this step adds. 1 is twice the size, and positive is larger |
| 1 rotate | What this step adds, in degrees. Positive is against the clock |
| 2 smart magnify, a double tap with two fingers | 0 |
| 3 swipe sideways | How far it has come since it began. 1 is a whole space, and positive goes to the space on the right |
| 4 swipe up or down | The same. Positive is up |
| 5 spread, with the thumb and three fingers | The same. Positive is apart |

- The sender turns the signs so that they are the same for every version of its system. The velocity has the sign of the amount, and
  matters at the end.
- 2 is a single step with the phase none. Every other gesture is a began, any number of changed, and an ended or cancelled. The receiver
  drops a step without its beginning, and ignores may begin.
- Only one gesture is open at a time. When another begins, the receiver first cancels the open one.
- The receiver cancels a swipe or spread at its last amount, and the others with 0, each with a velocity of 0.
- For a swipe that the receiver can't follow, the sender can send the `key` events of Control and an arrow instead, once at its end. That
  needs no feature.

### Control

1. The sender sends `enter`. Everything after it belongs to this time of control. Another `enter` begins again.
2. The receiver plays each event at once and answers each packet with `played`. It answers nothing while nobody is in control.
3. Meanwhile both sides send `alive` every 0.1 seconds. After 0.4 seconds without a packet from the other side, control is over.
4. The receiver sends `pushedBack` when the pointer goes back through the edge. The sender then ends control.
5. The sender ends control with `releaseAll`. Before that, it sends a gesture or scroll that isn't over once more, as cancelled.
   Neither computer gets the rest of it.

However control ends, the receiver cancels an open gesture and lets go of every key and button that is still down: at `releaseAll`,
`enter`, another `mode`, `goodbye`, a closed connection, silence, or when it sends another `state` than `ready`.
