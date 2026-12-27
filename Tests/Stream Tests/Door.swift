import Byte
import Stream
import Synchronization

struct Door: Stream.Reader, Stream.Writer {

    struct Shut: Swift.Error, Equatable {}

    final class Count: Sendable {

        private let closes = Atomic<Int>(0)

        var value: Int { closes.load(ordering: .sequentiallyConsistent) }

        func increment() { closes.add(1, ordering: .sequentiallyConsistent) }
    }

    let count: Count

    mutating func read(into output: inout OutputSpan<Byte>) async throws(Shut) -> Void? { throw Shut() }

    mutating func write(_ bytes: Span<Byte>) async throws(Shut) { throw Shut() }

    consuming func finish(_ bytes: Span<Byte>, _ end: Void) async throws(Shut) { throw Shut() }

    consuming func close() async { count.increment() }
}
