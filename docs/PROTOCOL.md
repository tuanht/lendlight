# Lendlight protocol

The sender and the receiver exchange messages over one byte stream, in both directions.
Every integer is little-endian. Nothing here depends on an Apple-only encoding.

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
- Until the connection is approved, the largest payload is 4096 bytes (4 KiB).
- A payload of exactly the limit is allowed.
- A frame is one message, so the 64 MiB also limit a frame. A 5120 x 2880 picture in BGR24 with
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
| 5      | frame           | Carries one video frame                        |
| 6      | ack             | Confirms that a frame was shown                |
| 7      | heartbeat       | Shows that the other side is still there       |
| 8      | requestKeyframe | Asks for a frame that needs no earlier frame   |
| 9      | status          | Reports the state of a side                    |
| 10     | goodbye         | Announces that the connection is about to end  |
| 11     | brightness      | Changes the brightness of the display          |
| 12     | mode            | Changes the display mode                       |
| 13     | input           | Carries an input event                         |

The layouts of `frame`, `ack` and `status` are below. `heartbeat` and `goodbye` have no payload.
The other payloads are not defined yet.

After `goodbye`, the other side does not connect again by itself. Without a `goodbye`, the sender
tries again until it works.

There is no handshake yet. The sender starts with a `frame` as soon as it is connected.

## Frame payload

One `frame` message carries the tiles of a picture that changed since the frame before,
or every tile. The receiver writes them over its own picture and keeps the rest.

| Offset | Size      | Field        | Value                                                    |
|--------|-----------|--------------|----------------------------------------------------------|
| 0      | 4         | frame number | Unsigned 32-bit                                          |
| 4      | 1         | pixel format | 0 = BGR24, 1 = NV12 full range, BT.709 matrix            |
| 5      | 1         | keyframe     | 1 = keyframe, holding every tile; otherwise 0            |
| 6      | 2         | tile size    | 64                                                       |
| 8      | 4         | width        | Picture width in pixels, 1 to 16384                      |
| 12     | 4         | height       | Picture height in pixels, 1 to 16384                     |
| 16     | 4         | tile count   | Number of tiles in this frame, may be 0                  |
| 20     | 8         | capture time | Nanoseconds, on the sender's own clock                   |
| 28     | 8 each    | tile table   | Per tile: index (`UInt32`), then stored size (`UInt32`)  |
| then   |           | tile bytes   | The tiles' stored bytes, in table order, with no gap     |

The payload ends with the last tile byte.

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
  The raw size is `w * h + 2 * ceil(w / 2) * ceil(h / 2)`.

Each tile is stored on its own, in one of two ways, told apart by its stored size:

- Stored size equal to the raw size: the raw bytes.
- Stored size below the raw size: one LZ4 block holding the raw bytes. This is the plain LZ4
  block format (`LZ4_compress_default` in liblz4), with no frame header, size prefix or checksum.
  It must decompress to exactly the raw size.

A stored size of 0 or above the raw size is not allowed.
A sender uses the LZ4 block only when it saves at least 10% of the raw size.

### Rejected frames

The receiver rejects a frame that breaks any rule above: a truncated payload or one with bytes left over,
an unknown pixel format, a keyframe byte other than 0 or 1, a tile size other than 64,
a width or height outside 1 to 16384, a tile count above the number of tiles in the grid,
an index outside the grid, out of order or repeated, a stored size of 0 or above the raw size,
a keyframe that does not hold every tile, or an LZ4 block that does not decompress to the raw size.

It also rejects a first frame that is not a keyframe, a frame number that is not above the one before,
and a picture size or pixel format it cannot show. So far it shows only 5120 x 2880 in BGR24.

On a rejected frame the receiver changes nothing in its picture and closes the connection.

## Order of frames

Each connection starts with a keyframe, and its frame numbers start at 1 and rise by 1.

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

The first 4 bytes, a `UInt32`, say what kind of status it is. A side ignores kinds it does not know.

### Kind 1: picture checksum

This is a debugging aid, which a sender needs only for tests. It follows directly after the frame it is about.

| Offset | Size | Field        | Value                                 |
|--------|------|--------------|---------------------------------------|
| 0      | 4    | kind         | 1                                     |
| 4      | 4    | frame number | The number of the frame just sent     |
| 8      | 32   | hash         | SHA-256 of the whole picture          |

The hash covers the picture as the receiver should have it after that frame: blue, green and red of
each pixel, row by row from the top left, with no padding and no alpha. The receiver compares it
with its own picture and logs the result. It sends no answer.
