public import Byte
public import Iterator

extension Stream {

    public struct Messages<Below: Stream.Reader & ~Copyable, Decoder: Stream.Decoder & ~Copyable>: ~Copyable
    where Below.End == Void {

        var below: Below

        public var decoder: Decoder

        let limit: Int

        let piece: Int

        var buffer: [Byte] = []

        var start = 0

        var state = State.open

        public init(_ below: consuming Below, _ decoder: consuming Decoder, limit: Int, piece: Int = 4096) {
            precondition(limit > 0 && piece > 0, "a message layer needs room")
            self.below = below
            self.decoder = decoder
            self.limit = limit
            self.piece = piece
        }
    }
}

extension Stream.Messages: Sendable where Below: Sendable & ~Copyable, Decoder: Sendable & ~Copyable {}

extension Stream.Messages where Below: ~Copyable, Decoder: ~Copyable {

    enum State { case open, drained, ended }

    public var buffered: Int { buffer.count - start }

    public consuming func surrender() -> Stream.Prefixed<Below> {
        Stream.Prefixed(buffer[start...], below)
    }
}

extension Stream.Messages: Iterator.Async.`Protocol` where Below: ~Copyable, Decoder: ~Copyable {

    public mutating func next() async throws(Failure) -> sending Decoder.Message? {
        while true {
            reading: while start < buffer.count {
                let step: Stream.Decoded<Decoder.Message>
                do throws(Decoder.Failure) { step = try decoder.decode(buffer.span.extracting(start...)) } catch { throw .message(error) }
                switch consume step {
                case .message(let message, let consumed):
                    start += consumed
                    return message
                case .more(let consumed):
                    start += consumed
                    if consumed == 0 { break reading }
                }
            }
            switch state {
            case .ended: return nil
            case .drained:
                state = .ended
                do throws(Decoder.Failure) { return try decoder.end(buffer.span.extracting(start...)) } catch { throw .message(error) }
            case .open: try await fill()
            }
        }
    }

    mutating func fill() async throws(Failure) {
        buffer.removeFirst(start)
        start = 0
        guard buffer.count < limit else { throw .limit(limit) }
        let room = min(piece, limit - buffer.count)
        let scratch = UnsafeMutableBufferPointer<Byte>.allocate(capacity: room)
        defer { unsafe scratch.deallocate() }
        var output = unsafe OutputSpan(buffer: scratch, initializedCount: 0)
        let end: Void?
        do throws(Below.Failure) { end = try await below.read(into: &output) } catch {
            _ = unsafe output.finalize(for: scratch)
            throw .below(error)
        }
        let count = unsafe output.finalize(for: scratch)
        unsafe buffer.append(contentsOf: UnsafeBufferPointer(rebasing: scratch[..<count]))
        if end != nil { state = .drained }
    }
}
