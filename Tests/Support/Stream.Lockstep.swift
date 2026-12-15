public import Byte_Test_Support
public import Stream

extension Stream { public enum Lockstep {} }

extension Stream.Lockstep {
    public typealias Failure = Stream.Memory.Failure

    actor Wire {
        var pending: [Byte] = []
        var taken = 0
        var close: Stream.Memory.Close?
        var abandoned = false
        var reader: CheckedContinuation<Void, Never>?
        var writer: CheckedContinuation<Void, Never>?

        func wakeReader() {
            reader?.resume()
            reader = nil
        }
        func wakeWriter() {
            writer?.resume()
            writer = nil
        }

        func read(into output: inout OutputSpan<Byte>) async throws(Failure) -> Void? {
            precondition(!output.isFull, "a read needs free capacity")
            while taken == pending.count {
                if Task.isCancelled { throw .cancelled }
                switch close {
                case .finished: return ()
                case .cut: throw .cut
                case nil: break
                }
                await withTaskCancellationHandler {
                    await withCheckedContinuation { if Task.isCancelled { $0.resume() } else { reader = $0 } }
                } onCancel: {
                    Task { await self.wakeReader() }
                }
            }
            let count = min(output.freeCapacity, pending.count - taken)
            for index in taken..<taken + count { output.append(pending[index]) }
            taken += count
            if taken == pending.count { wakeWriter() }
            return nil
        }
        func write(_ span: Span<Byte>) async throws(Failure) {
            if span.isEmpty { return }
            if abandoned { throw .closed }
            pending = []
            taken = 0
            for index in span.indices { pending.append(span[index]) }
            wakeReader()
            while taken < pending.count {
                if abandoned { throw .closed }
                if Task.isCancelled {
                    pending = []
                    taken = 0
                    throw .cancelled
                }
                await withTaskCancellationHandler {
                    await withCheckedContinuation { if Task.isCancelled { $0.resume() } else { writer = $0 } }
                } onCancel: {
                    Task { await self.wakeWriter() }
                }
            }
            pending = []
            taken = 0
        }
        func end(_ how: Stream.Memory.Close) {
            if close == nil { close = how }
            wakeReader()
        }
        func abandon() {
            abandoned = true
            pending = []
            taken = 0
            wakeWriter()
        }
    }

    public struct Reader: ~Copyable, Sendable, Stream.Reader {
        let wire: Wire
        init(wire: Wire) { self.wire = wire }
        deinit {
            let wire = wire
            Task { await wire.abandon() }
        }
        public mutating func read(into output: inout OutputSpan<Byte>) async throws(Failure) -> Void? { try await wire.read(into: &output) }
        public consuming func close() async { await wire.abandon() }
    }
    public struct Writer: ~Copyable, Sendable, Stream.Writer {
        let wire: Wire
        init(wire: Wire) { self.wire = wire }
        deinit {
            let wire = wire
            Task { await wire.end(.cut) }
        }
        public mutating func write(_ bytes: Span<Byte>) async throws(Failure) { try await wire.write(bytes) }
        public consuming func finish(_ bytes: Span<Byte>, _ end: Void) async throws(Failure) {
            try await wire.write(bytes)
            await wire.end(.finished)
        }
        public consuming func close() async { await wire.end(.cut) }
    }
    public typealias Duplex = Stream.Duplex<Reader, Writer>

    public static func pair() -> Stream.Laws.Pair<Reader, Writer> {
        let forth = Wire()
        let back = Wire()
        return .init(
            first: Duplex(reader: Reader(wire: back), writer: Writer(wire: forth)),
            second: Duplex(reader: Reader(wire: forth), writer: Writer(wire: back))
        )
    }
}
