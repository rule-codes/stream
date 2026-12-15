public import Byte
public import Stream
internal import Synchronization

// Helpers the laws and the uses share. No untyped throws: Embedded Swift has no `any Error`.

/// A one-place slot: put once, taken once. It moves a ~Copyable value into or out of a task.
public final class Slot<Value: ~Copyable & Sendable>: Sendable {
    let value: Mutex<Value?>
    public init(_ value: consuming Value) { self.value = Mutex(Optional(consume value)) }
    public init() { self.value = Mutex(nil) }
    public func take() -> Value? { value.withLock { $0.take() } }
    public func put(_ new: consuming Value) { var new: Value? = consume new; value.withLock { swap(&$0, &new) } }
}

/// Starts a task that owns `value`. One allocation (the slot) per task, none per operation.
public func detach<Value: ~Copyable & Sendable, T: Sendable>(
    _ value: consuming Value, _ body: @escaping @Sendable (consuming Value) async -> T
) -> Task<T, Never> {
    let slot = Slot(value)
    return Task { await body(slot.take()!) }
}

/// What a reading loop saw.
public enum Got<Failure: Error>: Sendable {
    case end([Byte])                 // bytes, then the clean end
    case failure([Byte], Failure)    // bytes, then a throw
    case emptyRead([Byte])           // a read gave no byte and no end: law 1 broken
    public var bytes: [Byte] { switch self { case .end(let b), .failure(let b, _), .emptyRead(let b): b } }
}

/// Reads until the end or a throw, `chunk` bytes at most per read; checks law 1 on every read.
public func collect<R: Stream.Reader & ~Copyable>(_ reader: inout R, chunk: Int = 1000, limit: Int = .max) async -> Got<R.Failure> {
    var all: [Byte] = []
    let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: chunk)
    defer { unsafe buffer.deallocate() }
    while all.count < limit {
        var output = unsafe OutputSpan(buffer: buffer, initializedCount: 0)
        let end: R.End?
        do throws(R.Failure) { end = try await reader.read(into: &output) } catch {
            let count = unsafe output.finalize(for: buffer)
            unsafe all.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[..<count]))
            return .failure(all, error)
        }
        let count = unsafe output.finalize(for: buffer)
        unsafe all.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[..<count]))
        if end != nil { return .end(all) }
        if count == 0 { return .emptyRead(all) }
    }
    return .end(all)
}

/// One read of at most `maximum` bytes.
public func readOnce<R: Stream.Reader & ~Copyable>(_ reader: inout R, maximum: Int) async throws(R.Failure) -> (bytes: [Byte], ended: Bool) {
    let buffer = UnsafeMutableBufferPointer<Byte>.allocate(capacity: maximum)
    defer { unsafe buffer.deallocate() }
    var output = unsafe OutputSpan(buffer: buffer, initializedCount: 0)
    let end: R.End?
    do throws(R.Failure) { end = try await reader.read(into: &output) } catch {
        _ = unsafe output.finalize(for: buffer); throw error
    }
    let count = unsafe output.finalize(for: buffer)
    return (unsafe Array(buffer[..<count]), end != nil)
}

/// Writes every byte of `bytes` in pieces of `piece`.
public func send<W: Stream.Writer & ~Copyable>(_ writer: inout W, _ bytes: [Byte], piece: Int = 65536) async throws(W.Failure) {
    var offset = 0
    while offset < bytes.count {
        let end = min(bytes.count, offset + piece)
        try await writer.write(bytes[offset..<end].span)
        offset = end
    }
}

public func pattern(_ count: Int, seed: Int = 31) -> [Byte] {
    (0..<count).map { (index: Int) -> Byte in
        let mixed: Int = (index &* seed &+ index) >> 8
        return Byte(bitPattern: UInt8(truncatingIfNeeded: mixed &+ index))
    }
}

#if hasFeature(Embedded) || arch(wasm32)
/// Embedded Swift 6.4.2 has no Task.sleep: a pause is a number of yields, not a time.
public func pause(milliseconds: UInt64) async { for _ in 0..<milliseconds * 20 { await Task.yield() } }
#else
public func pause(milliseconds: UInt64) async { try? await Task.sleep(nanoseconds: milliseconds * 1_000_000) }
#endif

/// Reads in another task while `body` writes in this one, then gives the reader back.
/// Swift 6.4.2 refuses the plain form: a ~Copyable half lent to `async let` can never be consumed (closed) again in that
/// function, and `async let` over an `inout` ~Copyable parameter is a compiler error ("can't verify"). So the reader moves
/// into a task through a slot and comes back through a second one: two allocations per concurrent section, none per read.
public func alongside<R: Stream.Reader & ~Copyable & Sendable, W: ~Copyable, T>(
    _ reader: inout R, chunk: Int = 1000, limit: Int = .max, _ writer: consuming W, _ body: (consuming W) async -> T
) async -> (Got<R.Failure>, T) {
    let back = Slot<R>()
    let task = detach(reader) { (r: consuming R) async -> Got<R.Failure> in
        var r = r; let got = await collect(&r, chunk: chunk, limit: limit); back.put(r); return got
    }
    let t = await body(writer)
    let got = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    reader = back.take()!
    return (got, t)
}

/// Writes `bytes` in pieces and finishes; false when a write threw.
public func sendAndFinish<W: Stream.Writer & ~Copyable>(_ writer: consuming W, _ bytes: [Byte], piece: Int = 65536) async -> Bool where W.End == Void {
    var writer = writer
    do throws(W.Failure) { try await send(&writer, bytes, piece: piece) } catch { await writer.close(); return false }
    do throws(W.Failure) { try await writer.finish() } catch { return false }
    return true
}

public func bytes(_ values: UInt8...) -> [Byte] { values.map(Byte.init(bitPattern:)) }
