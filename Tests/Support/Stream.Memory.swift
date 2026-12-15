public import Byte
internal import Lock
public import Stream

// The in-memory connection for tests: two one-way pipes, bounded, so that back-pressure is real.

extension Stream { public enum Memory {} }

extension Stream.Memory {
    /// How the writing side ended.
    enum Close: Sendable { case finished, cut }
    public enum Failure: Error, Equatable { case cut, closed, cancelled }

    /// One direction. A lock, not an actor, so that a dropped half can give up in a synchronous `deinit`.
    final class Pipe: Sendable {
        struct State {
            var bytes: [Byte] = [], close: Close? = nil, abandoned = false
            var reader: CheckedContinuation<Void, Never>? = nil, writer: CheckedContinuation<Void, Never>? = nil
        }
        let capacity: Int
        let state = Lock(State())
        init(capacity: Int) { self.capacity = capacity }

        enum Step { case gave, ended, failed(Failure), wait }
        func wakeReader() { let c = state.withLock { let c = $0.reader; $0.reader = nil; return c }; c?.resume() }
        func wakeWriter() { let c = state.withLock { let c = $0.writer; $0.writer = nil; return c }; c?.resume() }

        func read(into output: inout OutputSpan<Byte>) async throws(Failure) -> Void? {
            precondition(!output.isFull, "a read needs free capacity")
            while true {
                let cancelled = Task.isCancelled
                let room = output.freeCapacity
                let (taken, step) = state.withLock { (s: inout State) -> ([Byte], Step) in
                    if cancelled { return ([], .failed(.cancelled)) }
                    if !s.bytes.isEmpty { let n = min(room, s.bytes.count); let t = Array(s.bytes[..<n]); s.bytes.removeFirst(n); return (t, .gave) }
                    switch s.close { case .finished: return ([], .ended); case .cut: return ([], .failed(.cut)); case nil: return ([], .wait) }
                }
                switch step {
                case .gave: for byte in taken { output.append(byte) }; wakeWriter(); return nil
                case .ended: return ()
                case .failed(let failure): throw failure
                case .wait:
                    await withTaskCancellationHandler {
                        await withCheckedContinuation { c in
                            let cancelled = Task.isCancelled
                            let now = state.withLock { s in if cancelled || !s.bytes.isEmpty || s.close != nil { return true }; s.reader = c; return false }
                            if now { c.resume() }
                        }
                    } onCancel: { self.wakeReader() }
                }
            }
        }
        func write(_ span: Span<Byte>) async throws(Failure) {
            var offset = 0
            while offset < span.count {
                if Task.isCancelled { throw .cancelled }
                let room = state.withLock { $0.abandoned ? -1 : capacity - $0.bytes.count }
                if room < 0 { throw .closed }
                if room == 0 {
                    await withTaskCancellationHandler {
                        await withCheckedContinuation { c in
                            let cancelled = Task.isCancelled
                            let now = state.withLock { s in if cancelled || s.abandoned || s.bytes.count < capacity { return true }; s.writer = c; return false }
                            if now { c.resume() }
                        }
                    } onCancel: { self.wakeWriter() }
                    continue
                }
                var piece: [Byte] = []
                for index in offset..<min(offset + room, span.count) { piece.append(span[index]) }
                state.withLock { $0.bytes.append(contentsOf: piece) }
                offset += piece.count
                wakeReader()
            }
        }
        func end(_ how: Close) { state.withLock { if $0.close == nil { $0.close = how } }; wakeReader() }
        func abandon() { state.withLock { $0.abandoned = true; $0.bytes = [] }; wakeWriter() }
    }

    public struct Reader: ~Copyable, Sendable, Stream.Reader {
        let pipe: Pipe
        init(pipe: Pipe) { self.pipe = pipe }
        deinit { pipe.abandon() }
        public mutating func read(into output: inout OutputSpan<Byte>) async throws(Failure) -> Void? { try await pipe.read(into: &output) }
        public consuming func close() async {}                       // the deinit does it
    }
    public struct Writer: ~Copyable, Sendable, Stream.Writer {
        let pipe: Pipe
        init(pipe: Pipe) { self.pipe = pipe }
        deinit { pipe.end(.cut) }                                    // no effect after `finish`: the first end stays
        public mutating func write(_ bytes: Span<Byte>) async throws(Failure) { try await pipe.write(bytes) }
        public consuming func finish(_ bytes: Span<Byte>, _ end: Void) async throws(Failure) { try await pipe.write(bytes); pipe.end(.finished) }
        public consuming func close() async {}
    }
    public typealias Duplex = Stream.Duplex<Reader, Writer>
    @frozen public struct Ends: ~Copyable { public var first: Duplex; public var second: Duplex }

    public static func pair(capacity: Int = 4096) -> Ends {
        let forth = Pipe(capacity: capacity), back = Pipe(capacity: capacity)
        return Ends(first: Duplex(reader: Reader(pipe: back), writer: Writer(pipe: forth)), second: Duplex(reader: Reader(pipe: forth), writer: Writer(pipe: back)))
    }
}
