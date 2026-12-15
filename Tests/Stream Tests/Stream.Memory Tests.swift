import Byte
import Either
import Stream
import Stream_Test_Support
import Testing

private func kind(_ failure: Stream.Memory.Failure) -> Stream.Laws.Kind {
    switch failure {
    case .cut: .cut
    case .closed: .closed
    case .cancelled: .cancelled
    }
}

private func kind(_ failure: Either<Stream.Memory.Failure, Stream.Memory.Failure>) -> Stream.Laws.Kind {
    switch failure {
    case .left(let failure), .right(let failure): kind(failure)
    }
}

@Suite(.timeLimit(.minutes(1))) struct `Stream.Memory Tests` {

    @Test(arguments: [1, 64, 4096]) func `the in-memory pair keeps every law`(capacity: UInt) async {
        let broken = await Stream.Laws.check("memory, \(capacity)", traits: .init(tellsCut: true, stall: Int(capacity) + 1, read: { kind($0) }, write: { kind($0) }), milliseconds: 60_000) {
            let ends = Stream.Memory.pair(capacity: Cardinal(capacity))
            return Stream.Laws.Pair(first: ends.first, second: ends.second)
        }
        #expect(broken.isEmpty)
    }

    @Test func `the pair without a buffer keeps every law`() async {
        let broken = await Stream.Laws.check("lockstep", traits: .init(tellsCut: true, stall: 1, read: { kind($0) }, write: { kind($0) }), milliseconds: 60_000) {
            Stream.Lockstep.pair()
        }
        #expect(broken.isEmpty)
    }

    @Test(arguments: [0, 1]) func `a choice between two streams keeps every law`(side: Int) async {
        typealias Reader = Either<Stream.Memory.Reader, Stream.Lockstep.Reader>
        typealias Writer = Either<Stream.Memory.Writer, Stream.Lockstep.Writer>
        let broken = await Stream.Laws.check("either, \(side)", traits: .init(tellsCut: true, stall: 65, read: { kind($0) }, write: { kind($0) }), milliseconds: 60_000) {
            () -> Stream.Laws.Pair<Reader, Writer> in
            if side == 0 {
                let ends = Stream.Memory.pair(capacity: 64)
                return .init(
                    first: .init(reader: .left(ends.first.reader), writer: .left(ends.first.writer)),
                    second: .init(reader: .left(ends.second.reader), writer: .left(ends.second.writer))
                )
            }
            let ends = Stream.Lockstep.pair()
            return .init(
                first: .init(reader: .right(ends.first.reader), writer: .right(ends.first.writer)),
                second: .init(reader: .right(ends.second.reader), writer: .right(ends.second.writer))
            )
        }
        #expect(broken.isEmpty)
    }
}
