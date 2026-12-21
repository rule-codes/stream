import Byte
import Stream
import Stream_Test_Support
import Synchronization

enum Faulty {

    enum Fault: Sendable, Equatable {
        case reversed, emptyRead, finishDrops, forgetsEnd, finishEndsBoth, swallowsCancel
        case cutAsEnd, closedAsCut, halfDuplex, needsRoom, spoils, deaf, waitsForReader
    }

    typealias Failure = Stream.Memory.Failure

    final class Side: Sendable {
        let reading = Atomic<Bool>(false)
        let finished = Atomic<Bool>(false)
    }

    struct Reader: ~Copyable, Sendable, Stream.Reader {
        var base: Stream.Memory.Reader
        let fault: Fault
        let side: Side
        var first = true
        var ended = false

        mutating func read(into output: inout OutputSpan<Byte>) async throws(Failure) -> Void? {
            defer { first = false }
            switch fault {
            case .emptyRead where first: return nil
            case .forgetsEnd where ended: throw .closed
            case .finishEndsBoth where side.finished.load(ordering: .sequentiallyConsistent): return ()
            case .needsRoom where output.freeCapacity < 2: throw .closed
            default: break
            }
            side.reading.store(true, ordering: .sequentiallyConsistent)
            defer { side.reading.store(false, ordering: .sequentiallyConsistent) }
            do throws(Failure) {
                let end: Void? = try await base.read(into: &output)
                if end != nil { ended = true }
                return end
            } catch {
                switch (fault, error) {
                case (.swallowsCancel, .cancelled): return nil
                case (.cutAsEnd, .cut): return ()
                case (.spoils, _) where !output.isFull: output.append(Byte(bitPattern: 0xEE))
                case (.deaf, .cancelled): await Task.detached { await Stream.Laws.pause(milliseconds: 2000) }.value
                default: break
                }
                throw error
            }
        }

        consuming func close() async { await base.close() }
    }

    struct Writer: ~Copyable, Sendable, Stream.Writer {
        var base: Stream.Memory.Writer
        let fault: Fault
        let side: Side

        mutating func write(_ bytes: Span<Byte>) async throws(Failure) {
            if fault == .halfDuplex, side.reading.load(ordering: .sequentiallyConsistent) { throw .closed }
            if fault == .waitsForReader {
                let deadline = ContinuousClock.now.advanced(by: .milliseconds(2000))
                while side.reading.load(ordering: .sequentiallyConsistent), ContinuousClock.now < deadline, !Task.isCancelled { await Stream.Laws.pause(milliseconds: 1) }
            }
            do throws(Failure) {
                guard fault == .reversed else { return try await base.write(bytes) }
                var reversed: [Byte] = []
                for index in bytes.indices.reversed() { reversed.append(bytes[index]) }
                try await base.write(reversed.span)
            } catch { throw fault == .closedAsCut && error == .closed ? .cut : error }
        }

        consuming func finish(_ bytes: Span<Byte>, _ end: Void) async throws(Failure) {
            if fault == .finishEndsBoth { side.finished.store(true, ordering: .sequentiallyConsistent) }
            try await base.finish(fault == .finishDrops ? Span() : bytes, end)
        }

        consuming func close() async { await base.close() }
    }

    static func pair(_ fault: Fault, capacity: Cardinal = 64) -> Stream.Laws.Pair<Reader, Writer> {
        let ends = Stream.Memory.pair(capacity: capacity)
        let one = Side()
        let other = Side()
        return .init(
            first: .init(reader: Reader(base: ends.first.reader, fault: fault, side: one), writer: Writer(base: ends.first.writer, fault: fault, side: one)),
            second: .init(reader: Reader(base: ends.second.reader, fault: fault, side: other), writer: Writer(base: ends.second.writer, fault: fault, side: other))
        )
    }

    static func kind(_ failure: Failure) -> Stream.Laws.Kind {
        switch failure {
        case .cut: .cut
        case .closed: .closed
        case .cancelled: .cancelled
        }
    }

    static let traits = Stream.Laws.Traits<Reader, Writer>(tellsCut: true, stall: 65, read: { kind($0) }, write: { kind($0) })
}
