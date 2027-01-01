import Byte
import Iterator
import Standard_Library_Extensions_Test_Support
import Stream
import Stream_Test_Support
import Testing

private enum Wrong: Swift.Error { case open }

private typealias Quoted = Stream.Lines<[Byte], Wrong>

private let quoted = Quoted { line throws(Wrong) in
    let quote = Stream.Laws.bytes(34).first
    guard line.count > 1, line[0] == quote, let end = line.indices.last, line[end] == quote else { throw .open }
    return (1..<end).map { line[$0] }
}

private func text(_ text: StaticString) -> [Byte] {
    text.withUTF8Buffer { unsafe $0.map { Byte(bitPattern: $0) } }
}

private typealias Example = (bytes: [Byte], message: Result<[Byte], Wrong>)

private let examples: [Example] = [
    (text("\"one\"\n"), .success(text("one"))),
    (text("\"two\"\r\n"), .success(text("two"))),
    (text("bad\n"), .failure(.open)),
    (text("\"a\rb\"\n"), .success(text("a\rb"))),
]

@Suite(.hang) struct `Stream.Lines Tests` {

    @Test func `one value on each line keeps the laws, and a bad line does not end the stream`() async {
        #expect(await Stream.Laws.pieces(of: quoted, examples) == nil)
        #expect(await Stream.Laws.limit(of: quoted, examples[1]) == nil)
        #expect(await Stream.Laws.skipping(of: quoted, text("\r\n"), examples[0]) == nil)
        #expect(await Stream.Laws.skipping(of: quoted, text("\n"), examples[0]) == nil)
        for example in examples { #expect(await Stream.Laws.surrender(of: quoted, example) == nil) }
    }

    @Test(arguments: [text("\"one\""), text("\"one\"\r"), text("\"one\"\n"), text("\"one\"\r\n"), text("\"one\"\n\n")])
    func `the last value needs no line end`(input: [Byte]) async throws {
        let pair = Stream.Memory.pair()
        #expect(await Stream.Laws.finish(pair.first.writer, sending: input) == nil)
        var messages = Stream.Messages(pair.second.reader, quoted, limit: 64)
        let first = try await messages.next()
        #expect(first == .success(text("one")))
        let end = try await messages.next()
        #expect(end == nil)
    }

    @Test func `an end inside the last value throws`() async throws {
        let pair = Stream.Memory.pair()
        #expect(await Stream.Laws.finish(pair.first.writer, sending: text("\"one\"\n\"tw")) == nil)
        var messages = Stream.Messages(pair.second.reader, quoted, limit: 64)
        let first = try await messages.next()
        #expect(first == .success(text("one")))
        for _ in 0..<2 {
            do throws(Stream.Messages<Stream.Memory.Reader, Quoted>.Failure) {
                _ = try await messages.next()
                Issue.record("a cut value looked like a value or an end")
            } catch {
                let failed = if case .message(.open) = error { true } else { false }
                #expect(failed)
            }
        }
    }
}
