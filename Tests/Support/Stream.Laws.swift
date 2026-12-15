internal import Byte_Test_Support
public import Stream

extension Stream { public enum Laws {} }

extension Stream.Laws {
    public enum Kind: Sendable, Equatable { case cancelled, cut, closed, other }

    @frozen public struct Pair<R: Stream.Reader & ~Copyable, W: Stream.Writer & ~Copyable>: ~Copyable {
        public var first: Stream.Duplex<R, W>
        public var second: Stream.Duplex<R, W>
        public init(first: consuming Stream.Duplex<R, W>, second: consuming Stream.Duplex<R, W>) {
            self.first = first
            self.second = second
        }
    }

    public struct Traits<R: Stream.Reader & ~Copyable, W: Stream.Writer & ~Copyable>: Sendable {
        public var tellsCut: Bool
        public var stall: Int?
        public var readerCloseBreaksWriter: Bool
        public var read: @Sendable (R.Failure) -> Kind
        public var write: @Sendable (W.Failure) -> Kind
        public init(
            tellsCut: Bool,
            stall: Int?,
            readerCloseBreaksWriter: Bool = true,
            read: @escaping @Sendable (R.Failure) -> Kind,
            write: @escaping @Sendable (W.Failure) -> Kind
        ) {
            self.tellsCut = tellsCut
            self.stall = stall
            self.readerCloseBreaksWriter = readerCloseBreaksWriter
            self.read = read
            self.write = write
        }
    }

    public enum Verdict: Sendable {
        case pass(String)
        case fail(String)
        case notMet(String)
        case hang
        public var line: String {
            switch self {
            case .pass(let s): "ok      " + s
            case .fail(let s): "FAIL    " + s
            case .notMet(let s): "not met " + s
            case .hang: "HANG    (watchdog fired)"
            }
        }
    }

    public static func watch(milliseconds: UInt64, _ body: @escaping @Sendable () async -> Verdict) async -> Verdict {
        let gate = Ownership.Slot<CheckedContinuation<Verdict, Never>>()
        @Sendable func finish(_ v: Verdict) { if let c = gate.take() { c.resume(returning: v) } }
        return await withCheckedContinuation { (c: CheckedContinuation<Verdict, Never>) in
            gate.store(__unchecked: c)
            let cancel = Ownership.Slot<Task<Void, Never>>()
            let timer = Task {
                await pause(milliseconds: milliseconds)
                if Task.isCancelled { return }
                cancel.take()?.cancel()
                finish(.hang)
            }
            let work = Task {
                finish(await body())
                timer.cancel()
            }
            cancel.store(__unchecked: work)
        }
    }

    public typealias Law<R: Stream.Reader & ~Copyable, W: Stream.Writer & ~Copyable, E: Swift.Error> =
        @Sendable (@escaping @Sendable () async throws(E) -> Pair<R, W>, Traits<R, W>) async -> Verdict

    public static func check<R, W, E: Swift.Error>(
        _ name: String,
        traits: Traits<R, W>,
        milliseconds: UInt64 = 5000,
        _ make: @escaping @Sendable () async throws(E) -> Pair<R, W>
    ) async -> [String]
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let laws: [(String, Law<R, W, E>)] = [
            ("order", order), ("empty write", emptyWrite), ("end with last bytes", endWithLastBytes), ("the end stays", endStays),
            ("finish, then read the rest", finishThenRead), ("cancel a waiting read, lose nothing", cancelRead),
            ("cancel a waiting write", cancelWrite), ("close wakes the reader on the other side", closeWakesReader),
            ("closing the reader breaks the other side's writer", closeBreaksWriter), ("both directions at once, 1 MiB", bothWays),
            ("read with capacity one", capacityOne), ("cut versus end", cutVersusEnd),
            ("a dropped half gives up", dropped), ("concurrently", together), ("session: the body ends while the reader waits", session),
        ]
        var broken: [String] = []
        for (law, run) in laws {
            let verdict = await watch(milliseconds: milliseconds) { await run(make, traits) }
            switch verdict {
            case .fail, .hang: broken.append(name + ", " + law + ": " + verdict.line)
            default: break
            }
        }
        return broken
    }

    static func open<R: ~Copyable, W: ~Copyable, E>(_ make: @Sendable () async throws(E) -> Pair<R, W>) async -> Pair<R, W>? {
        do throws(E) { return try await make() } catch { return nil }
    }

    static func order<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let sent = pattern(3000)
        let (result, ok) = await alongside(&reader, pair.first.writer) { (w: consuming W) async -> Bool in
            var w = w
            do throws(W.Failure) { for piece in 0..<3 { try await w.write(sent[piece * 1000..<(piece + 1) * 1000].span) } } catch {
                await w.close()
                return false
            }
            do throws(W.Failure) { try await w.finish() } catch { return false }
            return true
        }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        guard ok else { return .fail("write threw") }
        guard case .end(let bytes) = result else { return .fail("no clean end") }
        return bytes == sent ? .pass("3 writes of 1000 bytes arrive in order") : .fail("bytes differ")
    }

    static func emptyWrite<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let (result, ok) = await alongside(&reader, pair.first.writer) { (w: consuming W) async -> Bool in
            var w = w
            do throws(W.Failure) {
                try await w.write(Span())
                try await w.write(bytes(1).span)
                try await w.write(Span())
            } catch {
                await w.close()
                return false
            }
            do throws(W.Failure) { try await w.finish() } catch { return false }
            return true
        }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        guard ok else { return .fail("write threw") }
        switch result {
        case .end(let b) where b == bytes(1): return .pass("empty writes are no-ops; no read gave zero bytes without the end")
        case .emptyRead: return .fail("a read gave zero bytes and no end (law 1)")
        default: return .fail("wrong bytes or no end")
        }
    }

    static func endWithLastBytes<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let (result, ok) = await alongside(&reader, pair.first.writer) { (w: consuming W) async -> Bool in
            do throws(W.Failure) {
                try await w.finish(bytes(1, 2, 3).span, ())
                return true
            } catch { return false }
        }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        guard ok else { return .fail("finish threw") }
        guard case .end(bytes(1, 2, 3)) = result else { return .fail("expected [1, 2, 3] then the end") }
        return .pass("finish([1, 2, 3]) gives the bytes, then the end")
    }

    static func endStays<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let (result, _) = await alongside(&reader, pair.first.writer) { (w: consuming W) async -> Bool in
            do throws(W.Failure) {
                try await w.finish(bytes(5).span, ())
                return true
            } catch { return false }
        }
        guard case .end(bytes(5)) = result else {
            await reader.close()
            return .fail("no end")
        }
        var verdict = Verdict.pass("three reads after the end give the end again")
        for _ in 0..<3 {
            do throws(R.Failure) {
                let r = try await read(once: &reader, maximum: 8)
                if !r.ended || !r.bytes.isEmpty {
                    verdict = .fail("a read after the end gave \(r.bytes.count) bytes, ended: \(r.ended)")
                    break
                }
            } catch {
                verdict = .fail("a read after the end threw")
                break
            }
        }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        return verdict
    }

    static func finishThenRead<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var aReader = pair.first.reader
        var bReader = pair.second.reader
        let (atB, okA) = await alongside(&bReader, pair.first.writer) { (w: consuming W) async -> Bool in
            do throws(W.Failure) {
                try await w.finish()
                return true
            } catch { return false }
        }
        guard okA, case .end([]) = atB else {
            await aReader.close()
            await bReader.close()
            await pair.second.writer.close()
            return .fail("B did not see the end")
        }
        let (atA, okB) = await alongside(&aReader, pair.second.writer) { (w: consuming W) async -> Bool in await finish(w, sending: bytes(9, 9, 9)) == nil }
        await aReader.close()
        await bReader.close()
        guard okB else { return .fail("B's write after A's finish threw") }
        guard case .end(bytes(9, 9, 9)) = atA else { return .fail("A did not read B's bytes after its own finish") }
        return .pass("after A finishes, B still writes and A reads it")
    }

    static func cancelRead<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        let back = Ownership.Slot<R>()
        let waiting = detach(pair.second.reader) { (reader: consuming R) async -> Kind? in
            var reader = reader
            var kind: Kind? = nil
            do throws(R.Failure) { _ = try await read(once: &reader, maximum: 8) } catch { kind = t.read(error) }
            back.store(__unchecked: reader)
            return kind
        }
        await pause(milliseconds: 50)
        waiting.cancel()
        let kind = await waiting.value
        guard var reader = back.take() else { return .fail("reader not returned") }
        let (result, _) = await alongside(&reader, limit: 3, pair.first.writer) { (w: consuming W) async -> Bool in
            var w = w
            do throws(W.Failure) { try await w.write(bytes(7, 8, 9).span) } catch {
                await w.close()
                return false
            }
            await w.close()
            return true
        }
        await reader.close()
        await pair.first.reader.close()
        await pair.second.writer.close()
        guard kind == .cancelled else { return .fail(kind == nil ? "the read returned, it was not cancelled" : "the cancelled read threw another kind") }
        return result.bytes == bytes(7, 8, 9) ? .pass("the cancelled read threw; the next read had [7, 8, 9]") : .fail("bytes lost: got \(result.bytes)")
    }

    static func cancelWrite<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let stall = t.stall else { return .notMet("the conformer buffers without bound: a write never waits") }
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let big = pattern(stall)
        let waiting = detach(pair.first.writer) { (writer: consuming W) async -> Kind? in
            var writer = writer
            var kind: Kind? = nil
            do throws(W.Failure) { try await send(&writer, big, piece: big.count) } catch { kind = t.write(error) }
            await writer.close()
            return kind
        }
        await pause(milliseconds: 50)
        waiting.cancel()
        let kind = await waiting.value
        let result = await collect(&reader, chunk: 65536)
        await reader.close()
        await pair.first.reader.close()
        await pair.second.writer.close()
        guard kind == .cancelled else { return .fail(kind == nil ? "the write did not wait (stall too small?)" : "the write threw, not as a cancellation") }
        let after: String
        switch result {
        case .end: after = "the end"
        case .failure(_, let f): after = t.read(f) == .cut ? "a cut" : "a failure"
        case .emptyRead: return .fail("empty read")
        }
        return .pass("the waiting write threw; the reader got \(result.bytes.count) of \(stall) bytes, then " + after)
    }

    static func closeWakesReader<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let (result, _) = await alongside(&reader, pair.first) { (d: consuming Stream.Duplex<R, W>) async -> Bool in
            await pause(milliseconds: 30)
            await d.close()
            return true
        }
        await reader.close()
        await pair.second.writer.close()
        switch result {
        case .end: return .pass("woke with the end")
        case .failure(_, let f): return .pass("woke with a throw (\(t.read(f)))")
        case .emptyRead: return .fail("empty read")
        }
    }

    static func closeBreaksWriter<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var writer = pair.first.writer
        await pair.second.reader.close()
        var written = 0
        var kind: Kind? = nil
        let piece = pattern(4096)
        do throws(W.Failure) {
            while written < 8 << 20 {
                try await writer.write(piece.span)
                written += piece.count
            }
        } catch { kind = t.write(error) }
        await writer.close()
        await pair.first.reader.close()
        await pair.second.writer.close()
        if let kind { return .pass("a write threw (\(kind)) after \(written) bytes") }
        return t.readerCloseBreaksWriter ? .fail("8 MiB accepted after the reader closed") : .notMet("writes go on after the reader closed (declared)")
    }

    static func bothWays<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var aReader = pair.first.reader
        var bReader = pair.second.reader
        let forth = pattern(1 << 20, seed: 31)
        let back = pattern(1 << 20, seed: 17)
        let other = detach(pair.second.writer) { (w: consuming W) async -> Bool in await finish(w, sending: back, piece: 16384) == nil }
        let (atB, (atA, okA)) = await alongside(&bReader, chunk: 4096, pair.first.writer) { (w: consuming W) async -> (Got<R.Failure>, Bool) in
            await alongside(&aReader, chunk: 4096, w) { (w: consuming W) async -> Bool in await finish(w, sending: forth, piece: 16384) == nil }
        }
        let okB = await other.value
        await aReader.close()
        await bReader.close()
        guard okA, okB else { return .fail("a write threw") }
        guard case .end(let b) = atB, case .end(let a) = atA else { return .fail("no clean end") }
        return b == forth && a == back ? .pass("1 MiB each way, at the same time") : .fail("bytes differ")
    }

    static func capacityOne<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let sent = pattern(600)
        let (result, ok) = await alongside(&reader, chunk: 1, pair.first.writer) { (w: consuming W) async -> Bool in await finish(w, sending: sent) == nil }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        guard ok else { return .fail("write threw") }
        guard case .end(let b) = result, b == sent else { return .fail("wrong bytes or no end") }
        return .pass("600 reads of one byte, then the end")
    }

    static func cutVersusEnd<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let (result, _) = await alongside(&reader, pair.first.writer) { (w: consuming W) async -> Bool in
            var w = w
            do throws(W.Failure) { try await w.write(bytes(1, 2).span) } catch {
                await w.close()
                return false
            }
            await w.close()
            return true
        }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        switch result {
        case .failure(bytes(1, 2), let f) where t.read(f) == .cut: return t.tellsCut ? .pass("[1, 2], then a cut") : .fail("declared as not telling, but it does")
        case .end(bytes(1, 2)): return t.tellsCut ? .fail("close without finish read as a clean end") : .notMet("close without finish reads as a clean end (declared)")
        case .failure(let b, let f): return .fail("bytes \(b.count), then a failure of kind \(t.read(f))")
        default: return .fail("unexpected result")
        }
    }

    static func dropped<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        var reader = pair.second.reader
        let (result, _) = await alongside(&reader, pair.first) { (d: consuming Stream.Duplex<R, W>) async -> Bool in
            await pause(milliseconds: 30)
            _ = consume d
            return true
        }
        switch result {
        case .end: return .pass("the other side woke with the end")
        case .failure(_, let f): return .pass("the other side woke with a throw (\(t.read(f)))")
        case .emptyRead: return .fail("empty read")
        }
    }

    static func together<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        let sent = pattern(300_000)
        let other = detach(pair.second) { (d: consuming Stream.Duplex<R, W>) async -> Bool in
            let (got, ok) = await d.concurrently(reading: { await collect(&$0) }, writing: { await finish($0, sending: sent) == nil })
            if case .end(let b) = got { return ok && b == sent }
            return false
        }
        let (got, ok) = await pair.first.concurrently(reading: { await collect(&$0) }, writing: { await finish($0, sending: sent) == nil })
        guard await other.value, ok, case .end(let b) = got, b == sent else { return .fail("bytes differ or a throw") }
        return .pass("300,000 bytes each way, read in a child, written in the caller's task")
    }

    static func session<R, W, E>(_ make: @escaping @Sendable () async throws(E) -> Pair<R, W>, _ t: Traits<R, W>) async -> Verdict
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard let pair = await open(make) else { return .fail("make") }
        let second = pair.second
        let result = await pair.first.session(reading: { _ = await collect(&$0) }) { (w: consuming W) async -> Int in
            await w.close()
            return 7
        }
        await second.close()
        return result == 7 ? .pass("the body's end cancelled the waiting read") : .fail("wrong result")
    }
}
