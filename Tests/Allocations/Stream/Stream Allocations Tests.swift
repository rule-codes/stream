#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Byte
    import Stream
    import Testing

    private struct Repeated: Stream.Reader {
        let line: [Byte]

        mutating func read(into output: inout OutputSpan<Byte>) async throws(Never) -> Void? {
            for byte in line where !output.isFull { output.append(byte) }
            return nil
        }

        consuming func close() async {}
    }

    extension Allocations {
        static let streamLine = [Byte](utf8: "abc\n")

        static let streamLines = Stream.Lines<Int, Never> { $0.count }

        static let streamParts = Stream.Parts(separators: [[Byte](utf8: "\n")])

        @Test
        func `Stream.Lines reads a line where it stands`() {
            Self.record("Stream.Lines.decode(_:)", expected: 0) {
                var lines = Self.streamLines
                Benchmark.consume(lines.decode(Self.streamLine.span))
            }
            Self.record("Stream.Lines.end(_:)", expected: 0) {
                var lines = Self.streamLines
                Benchmark.consume(lines.end(Self.streamLine.span))
            }
        }

        @Test
        func `Stream.Parts gives each part an array of its own`() {
            Self.record("Stream.Parts.decode(_:)", expected: 1) {
                var parts = Self.streamParts
                Benchmark.consume(parts.decode(Self.streamLine.span))
            }
            Self.record("Stream.Parts.end(_:)", expected: 1) {
                var parts = Self.streamParts
                Benchmark.consume(parts.end(Self.streamLine.span))
            }
        }

        @Test
        func `Stream.Messages reads through one piece of memory into one buffer`() {
            // CEILING: A first read makes the memory it reads into and the buffer that keeps its bytes, and the async call takes one more.
            Self.record("Stream.Messages.next()", expected: 3) { () async in
                var messages = Stream.Messages(Repeated(line: Self.streamLine), Self.streamLines, limit: 64, piece: 64)
                do { Benchmark.consume(try await messages.next()) } catch {}
            }
        }
    }
#endif
