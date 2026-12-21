public import Byte
public import Cardinal
public import Iterator

#if !hasFeature(Embedded)

    extension Stream {

        public struct Messages<
            Below: Stream.Reader & ~Copyable,
            Decoder: Stream.Decoder & ~Copyable
        >:
            ~Copyable
        where Below.End == Void {

            var below: Below

            public var decoder: Decoder

            let limit: Int

            let piece: Int

            var buffer: [Byte] = []

            var start = 0

            var taken = 0

            var again = false

            var state = State.open

            public init(
                _ below: consuming Below,
                _ decoder: consuming Decoder,
                limit: Cardinal,
                piece: Cardinal = 4096
            ) {
                precondition(limit > .zero && piece > .zero, "a message layer needs room")
                self.below = below
                self.decoder = decoder
                self.limit = Int(bitPattern: limit)
                self.piece = Int(bitPattern: piece)
            }
        }
    }

    extension Stream.Messages: Sendable
    where Below: Sendable & ~Copyable, Decoder: Sendable & ~Copyable {}

    extension Stream.Messages where Below: ~Copyable, Decoder: ~Copyable {

        public var buffered: Cardinal { Cardinal(UInt(buffer.count - start)) }

        public consuming func surrender() -> Stream.Prefixed<Below> {
            Stream.Prefixed(buffer[start...], below)
        }
    }

    extension Stream.Messages: Iterator.Async.`Protocol`
    where Below: ~Copyable, Decoder: ~Copyable {

        public mutating func next() async throws(Failure) -> sending Decoder.Message? {
            if case .broken(let failure) = state { throw .message(failure) }
            while true {
                reading: while start < buffer.count || again {
                    again = false
                    let step: Stream.Decoded<Decoder.Message>
                    do throws(Decoder.Failure) {
                        step = try decoder.decode(buffer.span.extracting(start...))
                    } catch {
                        state = .broken(error)
                        throw .message(error)
                    }
                    switch consume step {
                    case .message(let message, let consumed):
                        start += consumed
                        taken = 0
                        again = true
                        return message

                    case .more(let consumed):
                        start += consumed
                        taken += consumed
                        if consumed == 0 { break reading }

                    case .skipped(let consumed):
                        start += consumed
                        taken = 0
                        if consumed == 0 { break reading }
                    }
                }
                switch state {
                case .ended: return nil
                case .broken(let failure): throw .message(failure)

                case .drained:
                    state = .ended
                    do throws(Decoder.Failure) {
                        return try decoder.end(buffer.span.extracting(start...))
                    } catch {
                        state = .broken(error)
                        throw .message(error)
                    }

                case .open: try await fill()
                }
            }
        }

        mutating func fill() async throws(Failure) {
            buffer.removeFirst(start)
            start = 0
            let held = taken + buffer.count
            guard held < limit else { throw .limit }
            let room = min(piece, limit - held)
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

#endif
