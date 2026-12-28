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

A receiver of a message judges the header alone, before it reserves memory for the payload.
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
| 6      | ack             | Confirms that a frame arrived                  |
| 7      | heartbeat       | Shows that the other side is still there       |
| 8      | requestKeyframe | Asks for a frame that needs no earlier frame   |
| 9      | status          | Reports the state of a side                    |
| 10     | goodbye         | Announces that the connection is about to end  |
| 11     | brightness      | Changes the brightness of the display          |
| 12     | mode            | Changes the display mode                       |
| 13     | input           | Carries an input event                         |

The layout of each payload is not defined yet.
