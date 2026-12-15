# stream

Use this package when bytes arrive or leave in order, over a socket, a pipe, TLS or memory, and the code above must not depend on which one.

Class: atom.

## Install

- `.package(url: "https://github.com/rule-codes/stream", branch: "main")`
- `.product(name: "Stream", package: "stream")`
- `.product(name: "Stream Test Support", package: "stream")`

## Products

- `Stream` (library)
- `Stream Test Support` (library)

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Interface

### Stream

- `Stream` (enum)
- `Stream.Decoded` (enum)
- `Stream.Decoder` (protocol)
- `Stream.Duplex` (struct)
- `Stream.Messages` (struct)
- `Stream.Messages.Failure` (enum)
- `Stream.Prefixed` (struct)
- `Stream.Reader` (protocol)
- `Stream.Writer` (protocol)

## Laws

- A read needs free room in its output. It gives at least one byte, or the end, or it throws.
- The clean end is a value, and it stays: after it, every read gives the end again. It can come with the last bytes.
- A direction that is cut throws. It never looks like a clean end.
- A cancelled read throws and loses no byte: the next read gives it. The read returns only when nothing below can still write to its output.
- A reader takes no more from below than its caller asked for, unless its type says that it buffers.
- A write returns when every byte is accepted, in order. It can wait for the other side to read. When it throws, cancelled or not, an unknown part was accepted, and the direction is broken.
- `finish` is the clean end of one direction; the other stays open. A writer that is closed or dropped without `finish` gives up.
- Taking the fields of a `Stream.Duplex` apart splits the connection. A dropped half gives up, as with `close`.
- `Stream.Messages` holds at most the number of bytes that its caller states. A message that does not fit throws `limit`.
- An end inside a message throws; `Stream.Messages` gives `nil` only when the last message was whole. `surrender` gives the unused bytes to the next reader.
- A decoder sees the bytes it has not consumed, consumes a prefix, and gives at most one message.
