public import Byte_Test_Support
public import Stream

extension Stream.Laws {

    public static func detach<Value: ~Copyable & Sendable, T: Sendable>(
        _ value: consuming Value,
        _ body: @escaping @Sendable (consuming Value) async -> T
    ) -> Task<T, Never> {
        let slot = Ownership.Slot(value)
        return Task { await body(slot.take(__unchecked: ())) }
    }

    public enum Got<Failure: Swift.Error>: Sendable {
        case end([Byte])
        case failure([Byte], Failure)
        case emptyRead([Byte])
        case spoiled([Byte], Failure)
        public var bytes: [Byte] {
            switch self {
            case .end(let b), .failure(let b, _), .emptyRead(let b), .spoiled(let b, _): b
            }
        }
    }

    public static func collect<R: Stream.Reader & ~Copyable>(_ reader: inout R, chunk: Cardinal = 1000, limit: Cardinal = .max) async -> Got<R.Failure> {
        var all: [Byte] = []
        let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: Int(bitPattern: chunk))
        defer { unsafe buffer.deallocate() }
        while Cardinal(UInt(bitPattern: all.count)) < limit {
            var output = unsafe OutputSpan(buffer: buffer, initializedCount: 0)
            let end: R.End?
            do throws(R.Failure) { end = try await reader.read(into: &output) } catch {
                let count = unsafe output.finalize(for: buffer)
                unsafe all.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[..<count]))
                return count == 0 ? .failure(all, error) : .spoiled(all, error)
            }
            let count = unsafe output.finalize(for: buffer)
            unsafe all.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[..<count]))
            if end != nil { return .end(all) }
            if count == 0 { return .emptyRead(all) }
        }
        return .end(all)
    }

    public static func read<R: Stream.Reader & ~Copyable>(once reader: inout R, maximum: Cardinal) async throws(R.Failure) -> (bytes: [Byte], ended: Bool) {
        let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: Int(bitPattern: maximum))
        defer { unsafe buffer.deallocate() }
        var output = unsafe OutputSpan(buffer: buffer, initializedCount: 0)
        let end: R.End?
        do throws(R.Failure) { end = try await reader.read(into: &output) } catch {
            _ = unsafe output.finalize(for: buffer)
            throw error
        }
        let count = unsafe output.finalize(for: buffer)
        return (unsafe Array(buffer[..<count]), end != nil)
    }

    public static func send<W: Stream.Writer & ~Copyable>(_ writer: inout W, _ bytes: [Byte], piece: Cardinal = 65536) async throws(W.Failure) {
        var offset = 0
        while offset < bytes.count {
            let end = min(bytes.count, offset + Int(bitPattern: piece))
            try await writer.write(bytes[offset..<end].span)
            offset = end
        }
    }

    public static func pattern(_ count: Cardinal, seed: UInt = 31) -> [Byte] {
        let total = Int(bitPattern: count)
        let factor = Int(bitPattern: seed)
        let block = (0..<min(total, 65_536)).map { (index: Int) -> Byte in
            let mixed: Int = (index &* factor &+ index) >> 8
            return Byte(bitPattern: UInt8(truncatingIfNeeded: mixed &+ index))
        }
        var bytes = block
        bytes.reserveCapacity(total)
        while bytes.count < total {
            if total - bytes.count >= block.count { bytes += block } else { bytes += block[..<(total - bytes.count)] }
        }
        return bytes
    }

    public static func pause(milliseconds: UInt64) async {
        do { try await Task.sleep(nanoseconds: milliseconds * 1_000_000) } catch {}
    }

    public static func alongside<R: Stream.Reader & ~Copyable & Sendable, W: ~Copyable, T>(
        _ reader: inout R,
        chunk: Cardinal = 1000,
        limit: Cardinal = .max,
        _ writer: consuming W,
        _ body: (consuming W) async -> T
    ) async -> (Got<R.Failure>, T) {
        let back = Ownership.Slot<R>()
        let task = detach(reader) { (r: consuming R) async -> Got<R.Failure> in
            var r = r
            let got = await collect(&r, chunk: chunk, limit: limit)
            back.store(__unchecked: r)
            return got
        }
        let t = await body(writer)
        let got = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        reader = back.take(__unchecked: ())
        return (got, t)
    }

    public static func finish<W: Stream.Writer & ~Copyable>(_ writer: consuming W, sending bytes: [Byte], piece: Cardinal = 65536) async -> W.Failure? where W.End == Void {
        var writer = writer
        do throws(W.Failure) { try await send(&writer, bytes, piece: piece) } catch {
            await writer.close()
            return error
        }
        do throws(W.Failure) { try await writer.finish() } catch { return error }
        return nil
    }

    static let spoiling = Violation.Law(law: "A read that throws has written no byte into its output.")

    static func spoiled<Failure>(_ got: Got<Failure>) -> Violation? {
        guard case .spoiled(let bytes, _) = got else { return nil }
        return spoiling("a read threw after it wrote; \(bytes.count) bytes in all")
    }

    public static func bytes(_ values: UInt8...) -> [Byte] { values.map { Byte(bitPattern: $0) } }
}
