import Either
import Stream
import Testing

@Suite struct `Either+Stream.Reader Tests` {

    private static func close<Reader: Stream.Reader & ~Copyable>(_ reader: consuming Reader) async { await reader.close() }

    @Test func `closing either reader closes the one it holds`() async {
        let (left, right) = (Door.Count(), Door.Count())
        await Self.close(Either<Door, Door>.left(Door(count: left)))
        #expect(left.value == 1)
        await Self.close(Either<Door, Door>.right(Door(count: right)))
        #expect(right.value == 1)
    }
}
