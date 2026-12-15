import Byte
import Iterator
import Stream
import Stream_Test_Support
import Testing

private enum Wrong: Error { case inside }

private struct Framed: Stream.Decoder, Sendable {

    mutating func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        guard input.count >= 2 else { return .more(consumed: 0) }
        let count = 2 + Int(UInt8(bitPattern: input[0])) << 8 + Int(UInt8(bitPattern: input[1]))
        guard input.count >= count else { return .more(consumed: 0) }
        var body: [Byte] = []
        for index in 2..<count { body.append(input[index]) }
        return .message(body, consumed: count)
    }

    mutating func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? {
        guard rest.isEmpty else { throw .inside }
        return nil
    }
}

private struct Lines: Stream.Decoder, Sendable {

    var open: [Byte] = []

    mutating func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        for index in 0..<input.count {
            if UInt8(bitPattern: input[index]) == 10 {
                let line = open
                open = []
                return .message(line, consumed: index + 1)
            }
            open.append(input[index])
        }
        return .more(consumed: input.count)
    }

    mutating func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? {
        guard open.isEmpty else { throw .inside }
        return nil
    }
}

private enum End: Sendable { case clean, inside, below, limit }

private let plain: [[Byte]] = [pattern(1), [], bytes(65).flatMap { [Byte](repeating: $0, count: 300) }, bytes(1, 2, 3, 4, 5)]

private func framed(_ messages: ArraySlice<[Byte]>) -> [Byte] {
    messages.flatMap { bytes(UInt8($0.count >> 8), UInt8($0.count & 255)) + $0 }
}

private func lines(_ messages: ArraySlice<[Byte]>) -> [Byte] { messages.flatMap { $0 + bytes(10) } }

private func run<Decoder: Stream.Decoder & Sendable>(
    _ decoder: Decoder, _ input: [Byte], piece: Int, limit: Int = 1024, cut: Bool = false
) async -> (got: [[Byte]], end: End) where Decoder.Message == [Byte] {
    let pair = Stream.Memory.pair(capacity: 64)
    let duplex = Stream.Duplex(reader: pair.second.reader, writer: pair.first.writer)
    let reader = detach(duplex.reader) { reader -> (got: [[Byte]], end: End) in
        var messages = Stream.Messages(reader, decoder, limit: limit, piece: 50)
        var got: [[Byte]] = []
        do throws(Stream.Messages<Stream.Memory.Reader, Decoder>.Failure) {
            while let message = try await messages.next() { got.append(message) }
            return (got, .clean)
        } catch {
            switch error {
            case .below: return (got, .below)
            case .message: return (got, .inside)
            case .limit: return (got, .limit)
            }
        }
    }
    var writer = duplex.writer
    do {
        try await send(&writer, input, piece: piece)
        if cut { await writer.close() } else { try await writer.finish() }
    } catch {}
    return await reader.value
}

@Suite struct `Stream.Messages Tests` {

    @Test func `the same messages come out for every piece size`() async {
        for piece in 1...310 {
            let one = await run(Framed(), framed(plain[...]), piece: piece)
            let other = await run(Lines(), lines(plain[...]), piece: piece)
            #expect(one.got == plain && one.end == .clean)
            #expect(other.got == plain && other.end == .clean)
        }
    }

    @Test func `an end inside a message is never a clean end`() async {
        let input = framed(plain[...])
        let whole = Set((0...plain.count).map { framed(plain[..<$0]).count })
        for count in 1..<input.count {
            let result = await run(Framed(), Array(input[..<count]), piece: 7)
            #expect(result.end == (whole.contains(count) ? .clean : .inside))
            #expect(result.got == Array(plain[..<result.got.count]))
        }
    }

    @Test func `a cut below is a failure, also between two messages`() async {
        let result = await run(Framed(), framed(plain[...]), piece: 7, cut: true)
        #expect(result.got == plain)
        #expect(result.end == .below)
    }

    @Test func `a message that does not fit the limit is refused, and one that just fits is read`() async {
        let input = framed(plain[...])
        let refused = await run(Framed(), input, piece: 9, limit: 301)
        let fits = await run(Framed(), input, piece: 9, limit: 302)
        #expect(refused.got == Array(plain[..<2]) && refused.end == .limit)
        #expect(fits.got == plain && fits.end == .clean)
    }

    @Test func `a cancelled next loses no byte`() async throws {
        let pair = Stream.Memory.pair(capacity: 64)
        var writer = pair.first.writer
        let all = framed([bytes(1, 2, 3, 4)])
        try await send(&writer, Array(all[..<3]))
        let task = detach(Stream.Messages(pair.second.reader, Framed(), limit: 64)) { messages -> ([Byte]?, Bool) in
            var messages = messages
            var cancelled = false
            do { _ = try await messages.next() } catch { cancelled = true }
            let later = detach(messages) { messages -> [Byte]? in
                var messages = messages
                return try? await messages.next()
            }
            return (await later.value, cancelled)
        }
        await pause(milliseconds: 20)
        task.cancel()
        try await send(&writer, Array(all[3...]))
        let (message, cancelled) = await task.value
        #expect(cancelled)
        #expect(message == bytes(1, 2, 3, 4))
        try await writer.finish()
    }

    @Test func `after a change of protocol the next reader gets the unused bytes, then the rest`() async throws {
        let pair = Stream.Memory.pair(capacity: 64)
        var writer = pair.first.writer
        try await send(&writer, bytes(1, 10, 2, 3))
        var messages = Stream.Messages(pair.second.reader, Lines(), limit: 64)
        let first = try await messages.next()
        let held = messages.buffered
        var rest = messages.surrender()
        try await send(&writer, bytes(4))
        try await writer.finish()
        let got = await collect(&rest)
        #expect(first == bytes(1))
        #expect(held == 2)
        #expect(got.bytes == bytes(2, 3, 4))
    }
}
