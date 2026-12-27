public import Byte_Test_Support
public import Stream

extension Stream.Laws {

    enum Outcome<Message: Equatable> {
        case end([Message])
        case inside([Message])
        case limit([Message])

        var messages: [Message] {
            switch self {
            case .end(let messages), .inside(let messages), .limit(let messages): messages
            }
        }
    }

    static func decode<D: Stream.Decoder>(_ decoder: D, _ input: [Byte], piece: Int, limit: Int) async -> Outcome<D.Message> where D.Message: Equatable & Copyable {
        let pair = Stream.Memory.pair(capacity: Cardinal(UInt(input.count + 1)))
        _ = await finish(pair.first.writer, sending: input)
        var source = Stream.Messages(pair.second.reader, decoder, limit: Cardinal(UInt(limit)), piece: Cardinal(UInt(piece)))
        var messages: [D.Message] = []
        do throws(Stream.Messages<Stream.Memory.Reader, D>.Failure) {
            while let message = try await source.next() { messages.append(message) }
            return .end(messages)
        } catch {
            do throws(Stream.Messages<Stream.Memory.Reader, D>.Failure) {
                if let message = try await source.next() { messages.append(message) }
                return .end(messages)
            } catch {
                switch error {
                case .below, .message, .overrun: return .inside(messages)
                case .limit: return .limit(messages)
                }
            }
        }
    }

    public static func pieces<D: Stream.Decoder>(of decoder: D, _ messages: [(bytes: [Byte], message: D.Message)]) async -> Violation?
    where D.Message: Equatable & Copyable {
        let broken = Violation.Law(law: "The same messages come out, however the bytes are cut into reads.")
        let input = messages.flatMap(\.bytes)
        for piece in 1...max(input.count, 1) {
            guard case .end(let got) = await decode(decoder, input, piece: piece, limit: input.count + 1) else { return broken("no clean end with reads of \(piece)") }
            guard got == messages.map(\.message) else { return broken("\(got.count) other messages with reads of \(piece)") }
        }
        return nil
    }

    public static func truncation<D: Stream.Decoder>(of decoder: D, _ messages: [(bytes: [Byte], message: D.Message)]) async -> Violation?
    where D.Message: Equatable & Copyable {
        let broken = Violation.Law(law: "An end inside a message throws, and throws again when asked again; only an end after a whole message is clean.")
        let input = messages.flatMap(\.bytes)
        var whole: Set<Int> = [0]
        var total = 0
        for message in messages {
            total += message.bytes.count
            whole.insert(total)
        }
        for count in 0...input.count {
            let outcome = await decode(decoder, Array(input[..<count]), piece: 7, limit: input.count + 1)
            let clean = if case .end = outcome { true } else { false }
            guard clean == whole.contains(count) else { return broken("after \(count) bytes the end was \(clean ? "clean" : "not clean")") }
            guard outcome.messages == messages.prefix(outcome.messages.count).map(\.message) else { return broken("a wrong message after \(count) bytes") }
        }
        return nil
    }

    public static func limit<D: Stream.Decoder>(of decoder: D, _ message: (bytes: [Byte], message: D.Message)) async -> Violation?
    where D.Message: Equatable & Copyable {
        let broken = Violation.Law(law: "A message layer holds no more than its caller states, also where the decoder keeps the bytes.")
        let count = message.bytes.count
        guard case .end(let got) = await decode(decoder, message.bytes, piece: 7, limit: count), got == [message.message] else {
            return broken("a message of exactly the limit did not come out")
        }
        guard case .limit = await decode(decoder, message.bytes, piece: 7, limit: count - 1) else {
            return broken("a message one byte over the limit was not refused")
        }
        return nil
    }

    public static func skipping<D: Stream.Decoder>(of decoder: D, _ skipped: [Byte], _ message: (bytes: [Byte], message: D.Message)) async -> Violation?
    where D.Message: Equatable & Copyable {
        let broken = Violation.Law(law: "Input that gives no message never counts against the limit, however much of it comes.")
        let limit = max(skipped.count, message.bytes.count)
        let input = message.bytes + (0..<100).flatMap { _ in skipped } + message.bytes
        guard case .end(let got) = await decode(decoder, input, piece: 7, limit: limit) else { return broken("no clean end") }
        guard got == [message.message, message.message] else { return broken("\(got.count) messages in place of 2") }
        return nil
    }

    public static func surrender<D: Stream.Decoder>(of decoder: D, _ first: (bytes: [Byte], message: D.Message)) async -> Violation?
    where D.Message: Equatable & Copyable {
        let broken = Violation.Law(law: "`surrender` gives the bytes that the message layer did not use to the next reader, then the rest.")
        let pair = Stream.Memory.pair(capacity: Cardinal(UInt(first.bytes.count + 16)))
        var writer = pair.first.writer
        do throws(Stream.Memory.Failure) { try await send(&writer, first.bytes + bytes(1, 2, 3)) } catch { return broken("a write threw") }
        var messages = Stream.Messages(pair.second.reader, decoder, limit: 1_048_576)
        do throws(Stream.Messages<Stream.Memory.Reader, D>.Failure) {
            guard try await messages.next() == first.message else { return broken("the first message differs") }
        } catch { return broken("the first message threw") }
        var rest = messages.surrender()
        guard await finish(writer, sending: bytes(4, 5)) == nil else { return broken("a write threw") }
        let got = await collect(&rest)
        guard case .end(bytes(1, 2, 3, 4, 5)) = got else { return broken("\(got.bytes.count) of 5 bytes") }
        return nil
    }
}
