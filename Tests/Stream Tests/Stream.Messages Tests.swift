import Byte
import Iterator
import Standard_Library_Extensions_Test_Support
import Stream
import Stream_Test_Support
import Testing

private enum Wrong: Swift.Error { case inside }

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
        for index in input.indices {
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

private struct Commented: Stream.Decoder, Sendable {

    var lines = Lines()

    mutating func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        switch try lines.decode(input) {
        case .message(let line, let consumed):
            guard line.first != Stream.Laws.bytes(35).first else { return .skipped(consumed: consumed) }
            guard line.first != Stream.Laws.bytes(33).first else { throw .inside }
            return .message(line, consumed: consumed)

        case .more(let consumed): return .more(consumed: consumed)
        case .skipped(let consumed): return .skipped(consumed: consumed)
        }
    }

    mutating func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? { try lines.end(rest) }
}

private struct Echoed: Stream.Decoder, Sendable {

    var owed = false

    mutating func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        guard !owed else {
            owed = false
            return .message([], consumed: 0)
        }
        var framed = Framed()
        let step = try framed.decode(input)
        if case .message = step { owed = true }
        return step
    }

    mutating func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? {
        var framed = Framed()
        return try framed.end(rest)
    }
}

private struct Hasty: Stream.Decoder, Sendable {

    func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        var framed = Framed()
        let step = try framed.decode(input)
        guard case .more = step, input.count >= 2 else { return step }
        var body: [Byte] = []
        for index in 2..<input.count { body.append(input[index]) }
        return .message(body, consumed: input.count)
    }

    func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? {
        var framed = Framed()
        return try framed.end(rest)
    }
}

private struct Lax: Stream.Decoder, Sendable {

    func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        var framed = Framed()
        return try framed.decode(input)
    }

    func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? { nil }
}

private struct Greedy: Stream.Decoder, Sendable {

    func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        var framed = Framed()
        guard case .message(let message, _) = try framed.decode(input) else { return .more(consumed: 0) }
        return .message(message, consumed: input.count)
    }

    func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? {
        var framed = Framed()
        return try framed.end(rest)
    }
}

private struct Hoarding: Stream.Decoder, Sendable {

    var lines = Lines()

    mutating func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        let step = try lines.decode(input)
        guard case .more(let consumed) = step else { return step }
        return .skipped(consumed: consumed)
    }

    mutating func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? { try lines.end(rest) }
}

private struct Counting: Stream.Decoder, Sendable {

    var commented = Commented()

    mutating func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> {
        let step = try commented.decode(input)
        guard case .skipped(let consumed) = step else { return step }
        return .more(consumed: consumed)
    }

    mutating func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? { try commented.end(rest) }
}

private struct Misjudging: Stream.Decoder, Sendable {

    let step: Stream.Decoded<[Byte]>

    func decode(_ input: Span<Byte>) throws(Wrong) -> sending Stream.Decoded<[Byte]> { input.isEmpty ? .more(consumed: 0) : step }

    func end(_ rest: Span<Byte>) throws(Wrong) -> sending [Byte]? { nil }
}

private let plain: [[Byte]] = [Stream.Laws.pattern(1), [], Stream.Laws.bytes(65).flatMap { [Byte](repeating: $0, count: 300) }, Stream.Laws.bytes(1, 2, 3, 4, 5)]

private func framed(_ message: [Byte]) -> [Byte] { Stream.Laws.bytes(UInt8(message.count >> 8), UInt8(message.count & 255)) + message }

private func line(_ message: [Byte]) -> [Byte] { message + Stream.Laws.bytes(10) }

@Suite(.hang) struct `Stream.Messages Tests` {

    @Test func `a decoder that waits for a whole frame keeps every law`() async {
        let messages = plain.map { (bytes: framed($0), message: $0) }
        #expect(await Stream.Laws.pieces(of: Framed(), messages) == nil)
        #expect(await Stream.Laws.truncation(of: Framed(), messages) == nil)
        #expect(await Stream.Laws.limit(of: Framed(), messages[2]) == nil)
        #expect(await Stream.Laws.surrender(of: Framed(), messages[0]) == nil)
    }

    @Test func `a decoder that keeps the open message itself keeps every law`() async {
        let messages = plain.map { (bytes: line($0), message: $0) }
        #expect(await Stream.Laws.pieces(of: Lines(), messages) == nil)
        #expect(await Stream.Laws.truncation(of: Lines(), messages) == nil)
        #expect(await Stream.Laws.limit(of: Lines(), messages[2]) == nil)
        #expect(await Stream.Laws.surrender(of: Lines(), messages[0]) == nil)
    }

    @Test func `a decoder that skips input keeps every law`() async {
        let messages = plain.map { (bytes: line($0), message: $0) }
        #expect(await Stream.Laws.pieces(of: Commented(), messages) == nil)
        #expect(await Stream.Laws.limit(of: Commented(), messages[2]) == nil)
        #expect(await Stream.Laws.skipping(of: Commented(), Stream.Laws.bytes(35, 1, 2, 3, 10), messages[3]) == nil)
    }

    @Test(arguments: [-1, 4, .min, .max])
    func `a decoder that used less than nothing or more than it was given is a failure that stays`(consumed: Int) async throws {
        for step in [.message([], consumed: consumed), .more(consumed: consumed), .skipped(consumed: consumed)] as [Stream.Decoded<[Byte]>] {
            let pair = Stream.Memory.pair()
            #expect(await Stream.Laws.finish(pair.first.writer, sending: Stream.Laws.bytes(1, 2, 3)) == nil)
            var messages = Stream.Messages(pair.second.reader, Misjudging(step: step), limit: 64)
            for _ in 0..<2 {
                do throws(Stream.Messages<Stream.Memory.Reader, Misjudging>.Failure) {
                    _ = try await messages.next()
                    Issue.record("a wrong count gave a message or an end")
                } catch {
                    let overrun = if case .overrun = error { true } else { false }
                    #expect(overrun)
                }
            }
            #expect(messages.buffered == 3)
        }
    }

    @Test(arguments: [(0, 1), (1, 0), (0, 0)] as [(Cardinal, Cardinal)])
    func `a layer without room for one byte is over its limit`(limit: Cardinal, piece: Cardinal) async {
        let pair = Stream.Memory.pair()
        #expect(await Stream.Laws.finish(pair.first.writer, sending: line([])) == nil)
        var messages = Stream.Messages(pair.second.reader, Lines(), limit: limit, piece: piece)
        do throws(Stream.Messages<Stream.Memory.Reader, Lines>.Failure) {
            _ = try await messages.next()
            Issue.record("a byte came in without room for it")
        } catch {
            let limited = if case .limit = error { true } else { false }
            #expect(limited)
        }
    }

    @Test func `a limit beyond Int is no limit`() async throws {
        let pair = Stream.Memory.pair()
        #expect(await Stream.Laws.finish(pair.first.writer, sending: line(plain[0])) == nil)
        var messages = Stream.Messages(pair.second.reader, Lines(), limit: Cardinal(UInt.max))
        let first = try await messages.next()
        #expect(first == plain[0])
    }

    @Test func `a message that failed stays failed, also when good messages follow`() async throws {
        let pair = Stream.Memory.pair()
        let input = line(plain[0]) + line(Stream.Laws.bytes(33)) + line(plain[3])
        #expect(await Stream.Laws.finish(pair.first.writer, sending: input) == nil)
        var messages = Stream.Messages(pair.second.reader, Commented(), limit: 64)
        let first = try await messages.next()
        #expect(first == plain[0])
        for _ in 0..<3 {
            do throws(Stream.Messages<Stream.Memory.Reader, Commented>.Failure) {
                _ = try await messages.next()
                Issue.record("a message or an end came after the failure")
            } catch {
                let failed = if case .message(.inside) = error { true } else { false }
                #expect(failed)
            }
        }
    }

    @Test func `a cut below is a failure, also between two messages`() async throws {
        let pair = Stream.Memory.pair()
        var writer = pair.first.writer
        try await Stream.Laws.send(&writer, framed(plain[0]))
        await writer.close()
        var messages = Stream.Messages(pair.second.reader, Framed(), limit: 64)
        let first = try await messages.next()
        #expect(first == plain[0])
        do throws(Stream.Messages<Stream.Memory.Reader, Framed>.Failure) {
            _ = try await messages.next()
            Issue.record("the cut looked like an end")
        } catch {
            let cut = if case .below(.cut) = error { true } else { false }
            #expect(cut)
        }
    }

    @Test func `a message of zero bytes after another message comes out while the writer stays open`() async throws {
        let pair = Stream.Memory.pair()
        var writer = pair.first.writer
        try await Stream.Laws.send(&writer, framed(plain[3]))
        var messages = Stream.Messages(pair.second.reader, Echoed(), limit: 64)
        let first = try await messages.next()
        #expect(first == plain[3])
        let second = try await messages.next()
        #expect(second == [])
        try await writer.finish()
        let end = try await messages.next()
        #expect(end == nil)
    }

    @Test func `buffered counts the bytes that no message used yet`() async throws {
        let pair = Stream.Memory.pair()
        var writer = pair.first.writer
        try await Stream.Laws.send(&writer, framed(plain[3]) + Stream.Laws.bytes(0, 9, 1))
        var messages = Stream.Messages(pair.second.reader, Framed(), limit: 64)
        let before = messages.buffered
        #expect(before == .zero)
        let first = try await messages.next()
        #expect(first == plain[3])
        let after = messages.buffered
        #expect(after == 3)
        try await writer.finish()
    }

    @Test func `the room of one large message is given back once it is read, and what follows it stays`() async throws {
        let pair = Stream.Memory.pair(capacity: 131_072)
        let large = Stream.Laws.bytes(65).flatMap { [Byte](repeating: $0, count: 65_535) }
        #expect(await Stream.Laws.finish(pair.first.writer, sending: framed(large) + framed(plain[3]) + framed(plain[0])) == nil)
        var messages = Stream.Messages(pair.second.reader, Framed(), limit: 131_072)
        let first = try await messages.next()
        #expect(first == large)
        let room = messages.room
        #expect(room < 16_384)
        let second = try await messages.next()
        #expect(second == plain[3])
        let third = try await messages.next()
        #expect(third == plain[0])
        let end = try await messages.next()
        #expect(end == nil)
    }

    @Test func `closing a prefixed reader closes the reader below, also with the prefix unread`() async throws {
        let pair = Stream.Memory.pair()
        var writer = pair.first.writer
        await Stream.Prefixed(Stream.Laws.bytes(1, 2)[...], pair.second.reader).close()
        do throws(Stream.Memory.Failure) {
            try await Stream.Laws.send(&writer, Stream.Laws.bytes(3))
            Issue.record("the reader below is still open")
        } catch {
            #expect(error == .closed)
        }
    }

    @Test func `a cancelled next loses no byte`() async throws {
        let pair = Stream.Memory.pair(capacity: 64)
        var writer = pair.first.writer
        let all = framed(Stream.Laws.bytes(1, 2, 3, 4))
        try await Stream.Laws.send(&writer, Array(all[..<3]))
        let task = Stream.Laws.detach(Stream.Messages(pair.second.reader, Framed(), limit: 64)) { messages -> ([Byte]?, Bool) in
            var messages = messages
            var cancelled = false
            do { _ = try await messages.next() } catch { cancelled = true }
            let later = Stream.Laws.detach(messages) { messages -> [Byte]? in
                var messages = messages
                do throws(Stream.Messages<Stream.Memory.Reader, Framed>.Failure) { return try await messages.next() } catch { return nil }
            }
            return (await later.value, cancelled)
        }
        await Stream.Laws.pause(milliseconds: 20)
        task.cancel()
        try await Stream.Laws.send(&writer, Array(all[3...]))
        let (message, cancelled) = await task.value
        #expect(cancelled)
        #expect(message == Stream.Laws.bytes(1, 2, 3, 4))
        try await writer.finish()
    }

    @Test func `the laws of a decoder each report a faulty decoder`() async {
        let framedMessages = plain.map { (bytes: framed($0), message: $0) }
        let lineMessages = plain.map { (bytes: line($0), message: $0) }
        let pieces = await Stream.Laws.pieces(of: Hasty(), framedMessages)
        #expect(pieces?.law == "The same messages come out, however the bytes are cut into reads.")
        let truncation = await Stream.Laws.truncation(of: Lax(), framedMessages)
        #expect(truncation?.law == "An end inside a message throws, and throws again when asked again; only an end after a whole message is clean.")
        let limit = await Stream.Laws.limit(of: Hoarding(), lineMessages[2])
        #expect(limit?.law == "A message layer holds no more than its caller states, also where the decoder keeps the bytes.")
        let skipping = await Stream.Laws.skipping(of: Counting(), Stream.Laws.bytes(35, 1, 2, 3, 10), lineMessages[3])
        #expect(skipping?.law == "Input that gives no message never counts against the limit, however much of it comes.")
        let surrender = await Stream.Laws.surrender(of: Greedy(), framedMessages[0])
        #expect(surrender?.law == "`surrender` gives the bytes that the message layer did not use to the next reader, then the rest.")
    }
}
