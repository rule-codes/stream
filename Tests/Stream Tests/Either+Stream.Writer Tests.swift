import Either
import Stream
import Testing

@Suite struct `Either+Stream.Writer Tests` {

    private static func close<Writer: Stream.Writer & ~Copyable>(_ writer: consuming Writer) async { await writer.close() }

    @Test func `closing either writer closes the one it holds`() async {
        let (left, right) = (Door.Count(), Door.Count())
        await Self.close(Either<Door, Door>.left(Door(count: left)))
        #expect(left.value == 1)
        await Self.close(Either<Door, Door>.right(Door(count: right)))
        #expect(right.value == 1)
    }

    @Test func `a finish that fails says which writer failed`() async {
        await #expect(throws: Either<Door.Shut, Door.Shut>.left(Door.Shut())) { try await Either<Door, Door>.left(Door(count: Door.Count())).finish() }
        await #expect(throws: Either<Door.Shut, Door.Shut>.right(Door.Shut())) { try await Either<Door, Door>.right(Door(count: Door.Count())).finish() }
    }
}
