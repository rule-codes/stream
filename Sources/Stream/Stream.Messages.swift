public import Byte
public import Cardinal
public import Iterator
internal import _Concurrency

extension Stream {

    public struct Messages<Below: Stream.Reader & ~Copyable, Decoder: Stream.Decoder & ~Copyable>: ~Copyable
    where Below.End == Void {

        var below: Below

        public var decoder: Decoder

        let limit: Int

        let piece: Int

        var buffer: [Byte] = []

        var start = 0

        var taken = 0

        var again = false

        var isBroken = false

        var state = State.open

        public init(_ below: consuming Below, _ decoder: consuming Decoder, limit: Cardinal, piece: Cardinal = 4096) {
            self.below = below
            self.decoder = decoder
            self.limit = Int(clamping: limit)
            self.piece = Int(clamping: piece)
        }
    }
}

extension Stream.Messages: Sendable where Below: Sendable & ~Copyable, Decoder: Sendable & ~Copyable {}

extension Stream.Messages where Below: ~Copyable, Decoder: ~Copyable {

    static var kept: Int { 65_536 }

    public var buffered: Cardinal { Cardinal(UInt(clamping: buffer.count - start)) }

    package var room: Cardinal { Cardinal(UInt(clamping: buffer.capacity)) }

    public consuming func surrender() -> Stream.Prefixed<Below> {
        Stream.Prefixed(buffer[start...], below)
    }
}

extension Stream.Messages: Iterator.Async.`Protocol` where Below: ~Copyable, Decoder: ~Copyable {

    public mutating func next() async throws(Failure) -> sending Decoder.Message? {
        asking: while true {
            guard !isBroken else {
                if case .broken(let failure) = state { throw .message(failure) }
                throw .overrun
            }
            reading: while start < buffer.count || again {
                again = false
                let step: Stream.Decoded<Decoder.Message>
                do throws(Decoder.Failure) { step = try decoder.decode(buffer.span.extracting(droppingFirst: start)) } catch {
                    fail(error)
                    continue asking
                }
                let consumed = step.consumed
                guard use(consumed) else { continue asking }
                switch consume step {
                case .message(let message, _):
                    taken = 0
                    again = true
                    return message

                case .more:
                    taken += consumed
                    if consumed == 0 { break reading }

                case .skipped:
                    taken = 0
                    if consumed == 0 { break reading }
                }
            }
            switch state {
            case .ended, .broken: return nil

            case .drained:
                state = .ended
                do throws(Decoder.Failure) { return try decoder.end(buffer.span.extracting(droppingFirst: start)) } catch {
                    fail(error)
                    continue asking
                }

            case .open: try await fill()
            }
        }
    }

    mutating func fail(_ failure: Decoder.Failure) {
        isBroken = true
        state = .broken(failure)
    }

    mutating func use(_ consumed: Int) -> Bool {
        guard consumed >= 0, consumed <= buffer.count - start else {
            isBroken = true
            return false
        }
        start += consumed
        if buffer.capacity > Self.kept, buffer.count - start < buffer.capacity / 4 {
            buffer = Swift.Array(buffer[start...])
            start = 0
        }
        return true
    }

    mutating func fill() async throws(Failure) {
        buffer.removeFirst(start)
        start = 0
        let held = taken + buffer.count
        let room = min(piece, limit - held)
        guard room > 0 else { throw .limit }
        let scratch = UnsafeMutableBufferPointer<Byte>.allocate(capacity: room)
        defer { unsafe scratch.deallocate() }
        var output = unsafe OutputSpan(buffer: scratch, initializedCount: 0)
        let end: Void?
        do throws(Below.Failure) { end = try await below.read(into: &output) } catch { throw .below(error) }
        output.span.withUnsafeBufferPointer { bytes in unsafe buffer.append(contentsOf: bytes) }
        if end != nil { state = .drained }
    }
}
