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
        public var stall: Cardinal?
        public var readerCloseBreaksWriter: Bool
        public var volume: Cardinal
        public var read: @Sendable (R.Failure) -> Kind
        public var write: @Sendable (W.Failure) -> Kind
        public init(
            tellsCut: Bool,
            stall: Cardinal?,
            readerCloseBreaksWriter: Bool = true,
            volume: Cardinal = 1_048_576,
            read: @escaping @Sendable (R.Failure) -> Kind,
            write: @escaping @Sendable (W.Failure) -> Kind
        ) {
            self.tellsCut = tellsCut
            self.stall = stall
            self.readerCloseBreaksWriter = readerCloseBreaksWriter
            self.volume = volume
            self.read = read
            self.write = write
        }
    }

    public static func watch(milliseconds: UInt64, _ law: @escaping @Sendable () async -> Violation?) async -> Violation? {
        let broken = Violation.Law(law: "Every operation ends.")
        let gate = Ownership.Slot<CheckedContinuation<Violation?, Never>>()
        @Sendable func finish(_ violation: Violation?) { if let waiting = gate.take() { waiting.resume(returning: violation) } }
        return await withCheckedContinuation { (waiting: CheckedContinuation<Violation?, Never>) in
            gate.store(__unchecked: waiting)
            let cancel = Ownership.Slot<Task<Void, Never>>()
            let timer = Task {
                await pause(milliseconds: milliseconds)
                if Task.isCancelled { return }
                cancel.take()?.cancel()
                finish(broken("it hangs"))
            }
            let work = Task {
                finish(await law())
                timer.cancel()
            }
            cancel.store(__unchecked: work)
        }
    }

    public typealias Law<R: Stream.Reader & ~Copyable, W: Stream.Writer & ~Copyable, E: Swift.Error> =
        @Sendable (@escaping @Sendable () async throws(E) -> Pair<R, W>, Traits<R, W>) async -> Violation?

    public static func violations<R, W, E: Swift.Error>(
        traits: Traits<R, W>,
        milliseconds: UInt64 = 5000,
        of make: @escaping @Sendable () async throws(E) -> Pair<R, W>
    ) async -> [Violation]
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let laws: [Law<R, W, E>] = [
            { await order(of: $0, traits: $1) }, { await emptiness(of: $0, traits: $1) }, { await completion(of: $0, traits: $1) },
            { await end(of: $0, traits: $1) }, { await independence(of: $0, traits: $1) }, { await reading(of: $0, traits: $1) },
            { await writing(of: $0, traits: $1) }, { await interruption(of: $0, traits: $1) }, { await waking(of: $0, traits: $1) },
            { await refusal(of: $0, traits: $1) }, { await desertion(of: $0, traits: $1) },
            { await simultaneity(of: $0, traits: $1) }, { await room(of: $0, traits: $1) }, { await cut(of: $0, traits: $1) },
            { await abandonment(of: $0, traits: $1) }, { await concurrency(of: $0, traits: $1) }, { await session(of: $0, traits: $1) },
        ]
        var broken: [Violation] = []
        for law in laws {
            if let violation = await watch(milliseconds: milliseconds, { await law(make, traits) }) { broken.append(violation) }
        }
        return broken
    }

    static func open<R: ~Copyable, W: ~Copyable, E>(_ make: @Sendable () async throws(E) -> Pair<R, W>) async -> Pair<R, W>? {
        do throws(E) { return try await make() } catch { return nil }
    }

    public static func order<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "Bytes arrive in the order in which they were written.")
        guard let pair = await open(make) else { return broken("make") }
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
        if let spoiled = spoiled(result) { return spoiled }
        guard ok else { return broken("write threw") }
        guard case .end(let bytes) = result else { return broken("no clean end") }
        return bytes == sent ? nil : broken("bytes differ")
    }

    public static func emptiness<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "An empty write does nothing, and a read never gives zero bytes without the end.")
        guard let pair = await open(make) else { return broken("make") }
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
        if let spoiled = spoiled(result) { return spoiled }
        guard ok else { return broken("write threw") }
        switch result {
        case .end(let b) where b == bytes(1): return nil
        case .emptyRead: return broken("a read gave zero bytes and no end (law 1)")
        default: return broken("wrong bytes or no end")
        }
    }

    public static func completion<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "`finish` with bytes gives those bytes, then the end.")
        guard let pair = await open(make) else { return broken("make") }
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
        if let spoiled = spoiled(result) { return spoiled }
        guard ok else { return broken("finish threw") }
        guard case .end(bytes(1, 2, 3)) = result else { return broken("expected [1, 2, 3] then the end") }
        return nil
    }

    public static func end<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "The clean end is a value, and it stays: after it, every read gives the end again.")
        guard let pair = await open(make) else { return broken("make") }
        var reader = pair.second.reader
        let (result, _) = await alongside(&reader, pair.first.writer) { (w: consuming W) async -> Bool in
            do throws(W.Failure) {
                try await w.finish(bytes(5).span, ())
                return true
            } catch { return false }
        }
        guard case .end(bytes(5)) = result else {
            await reader.close()
            return spoiled(result) ?? broken("no end")
        }
        var verdict: Violation? = nil
        for _ in 0..<3 {
            do throws(R.Failure) {
                let r = try await read(once: &reader, maximum: 8)
                if !r.ended || !r.bytes.isEmpty {
                    verdict = broken("a read after the end gave \(r.bytes.count) bytes, ended: \(r.ended)")
                    break
                }
            } catch {
                verdict = broken("a read after the end threw")
                break
            }
        }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        return verdict
    }

    public static func independence<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "`finish` ends one direction; the other stays open.")
        guard let pair = await open(make) else { return broken("make") }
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
            return spoiled(atB) ?? broken("B did not see the end")
        }
        let (atA, okB) = await alongside(&aReader, pair.second.writer) { (w: consuming W) async -> Bool in await finish(w, sending: bytes(9, 9, 9)) == nil }
        await aReader.close()
        await bReader.close()
        if let spoiled = spoiled(atA) { return spoiled }
        guard okB else { return broken("B's write after A's finish threw") }
        guard case .end(bytes(9, 9, 9)) = atA else { return broken("A did not read B's bytes after its own finish") }
        return nil
    }

    public static func reading<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "A cancelled read throws and loses no byte: the next read gives it.")
        guard let pair = await open(make) else { return broken("make") }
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
        guard var reader = back.take() else { return broken("reader not returned") }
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
        if let spoiled = spoiled(result) { return spoiled }
        guard kind == .cancelled else { return broken(kind == nil ? "the read returned, it was not cancelled" : "the cancelled read threw another kind") }
        return result.bytes == bytes(7, 8, 9) ? nil : broken("bytes lost: got \(result.bytes)")
    }

    public static func writing<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "A write waits when the other side does not read, and goes on when it reads.")
        guard let stall = t.stall else { return nil }
        guard let pair = await open(make) else { return broken("make") }
        var reader = pair.second.reader
        let big = pattern(stall)
        let written = Ownership.Slot<Bool>()
        let waiting = detach(pair.first.writer) { (writer: consuming W) async -> Bool in
            var writer = writer
            do throws(W.Failure) { try await send(&writer, big, piece: Cardinal(UInt(big.count))) } catch {
                await writer.close()
                return false
            }
            written.store(__unchecked: true)
            do throws(W.Failure) { try await writer.finish() } catch { return false }
            return true
        }
        await pause(milliseconds: 50)
        let waited = written.take() == nil
        let result = await collect(&reader, chunk: 65536)
        let ok = await waiting.value
        await reader.close()
        await pair.first.reader.close()
        await pair.second.writer.close()
        if let spoiled = spoiled(result) { return spoiled }
        guard waited else { return broken("the write did not wait (stall too small?)") }
        guard ok else { return broken("the write threw") }
        guard case .end(let b) = result, b == big else { return broken("bytes lost or no clean end") }
        return nil
    }

    public static func interruption<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "A cancelled write throws `.cancelled`, and what arrived is a prefix of its bytes; after it, the writer can only be closed.")
        guard let stall = t.stall else { return nil }
        guard let pair = await open(make) else { return broken("make") }
        var reader = pair.second.reader
        let big = pattern(stall)
        let waiting = detach(pair.first.writer) { (writer: consuming W) async -> Kind? in
            var writer = writer
            var kind: Kind? = nil
            do throws(W.Failure) { try await send(&writer, big, piece: Cardinal(UInt(big.count))) } catch { kind = t.write(error) }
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
        if let spoiled = spoiled(result) { return spoiled }
        guard kind == .cancelled else { return broken(kind == nil ? "the write did not wait (stall too small?)" : "the write threw \(kind.map { "\($0)" } ?? ""), not `.cancelled`") }
        guard result.bytes.count <= big.count, Array(big[..<result.bytes.count]) == result.bytes else { return broken("\(result.bytes.count) bytes arrived that are not a prefix of the write") }
        switch result {
        case .failure(_, let f) where t.read(f) == .cut: return t.tellsCut ? nil : broken("the close read as a cut, from a stream that does not tell one")
        case .end: return t.tellsCut ? broken("the close read as a clean end") : nil
        case .emptyRead: return broken("a read gave no byte and no end")
        case .failure(_, let f), .spoiled(_, let f): return broken("the close read as a failure of kind \(t.read(f))")
        }
    }

    public static func waking<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "A close wakes the reader on the other side.")
        guard let pair = await open(make) else { return broken("make") }
        var reader = pair.second.reader
        let (result, _) = await alongside(&reader, pair.first) { (d: consuming Stream.Duplex<R, W>) async -> Bool in
            await pause(milliseconds: 30)
            await d.close()
            return true
        }
        await reader.close()
        await pair.second.writer.close()
        return spoiled(result) ?? given(up: result, traits: t, broken)
    }

    static func given<R, W, F>(up result: Got<F>, traits t: Traits<R, W>, _ broken: Violation.Law) -> Violation?
    where R: Stream.Reader & ~Copyable, W: Stream.Writer & ~Copyable, F == R.Failure {
        switch result {
        case .failure(_, let f) where t.read(f) == .cut: t.tellsCut ? nil : broken("a cut, from a stream that does not tell one")
        case .end: t.tellsCut ? broken("a clean end, not a cut") : nil
        case .emptyRead: broken("a read gave no byte and no end")
        case .failure(_, let f), .spoiled(_, let f): broken("a failure of kind \(t.read(f))")
        }
    }

    public static func refusal<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard t.readerCloseBreaksWriter else { return nil }
        let broken = Violation.Law(law: "A closed reader makes a later write on the other side throw.")
        guard let pair = await open(make) else { return broken("make") }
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
        guard let kind else { return broken("8 MiB accepted after the reader closed") }
        return kind == .closed ? nil : broken("the write threw a failure of kind \(kind), not `.closed`")
    }

    public static func desertion<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        guard t.readerCloseBreaksWriter, let stall = t.stall else { return nil }
        let broken = Violation.Law(law: "A write that waits throws `.closed` when the other side is dropped.")
        guard let pair = await open(make) else { return broken("make") }
        let big = pattern(stall)
        let waiting = detach(pair.first.writer) { (writer: consuming W) async -> Kind? in
            var writer = writer
            var kind: Kind? = nil
            do throws(W.Failure) { try await send(&writer, big, piece: Cardinal(UInt(big.count))) } catch { kind = t.write(error) }
            await writer.close()
            return kind
        }
        await pause(milliseconds: 50)
        let dropped = pair.second.reader
        _ = consume dropped
        let kind = await waiting.value
        await pair.first.reader.close()
        await pair.second.writer.close()
        guard let kind else { return broken("the write ended without a throw") }
        return kind == .closed ? nil : broken("the write threw a failure of kind \(kind), not `.closed`")
    }

    public static func simultaneity<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "Both directions move bytes at the same time.")
        guard let pair = await open(make) else { return broken("make") }
        var aReader = pair.first.reader
        var bReader = pair.second.reader
        let forth = pattern(t.volume, seed: 31)
        let back = pattern(t.volume, seed: 17)
        let other = detach(pair.second.writer) { (w: consuming W) async -> Bool in await finish(w, sending: back, piece: 16384) == nil }
        let (atB, (atA, okA)) = await alongside(&bReader, chunk: 4096, pair.first.writer) { (w: consuming W) async -> (Got<R.Failure>, Bool) in
            await alongside(&aReader, chunk: 4096, w) { (w: consuming W) async -> Bool in await finish(w, sending: forth, piece: 16384) == nil }
        }
        let okB = await other.value
        await aReader.close()
        await bReader.close()
        if let spoiled = spoiled(atA) ?? spoiled(atB) { return spoiled }
        guard okA, okB else { return broken("a write threw") }
        guard case .end(let b) = atB, case .end(let a) = atA else { return broken("no clean end") }
        return b == forth && a == back ? nil : broken("bytes differ")
    }

    public static func room<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "A read with room for one byte gives one byte.")
        guard let pair = await open(make) else { return broken("make") }
        var reader = pair.second.reader
        let sent = pattern(600)
        let (result, ok) = await alongside(&reader, chunk: 1, pair.first.writer) { (w: consuming W) async -> Bool in await finish(w, sending: sent) == nil }
        await pair.first.reader.close()
        await pair.second.writer.close()
        await reader.close()
        if let spoiled = spoiled(result) { return spoiled }
        guard ok else { return broken("write threw") }
        guard case .end(let b) = result, b == sent else { return broken("wrong bytes or no end") }
        return nil
    }

    public static func cut<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "A direction that is cut throws; it never looks like a clean end.")
        guard let pair = await open(make) else { return broken("make") }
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
        if let spoiled = spoiled(result) { return spoiled }
        switch result {
        case .failure(bytes(1, 2), let f) where t.read(f) == .cut: return t.tellsCut ? nil : broken("declared as not telling, but it does")
        case .end(bytes(1, 2)): return t.tellsCut ? broken("close without finish read as a clean end") : nil
        case .failure(let b, let f): return broken("bytes \(b.count), then a failure of kind \(t.read(f))")
        default: return broken("unexpected result")
        }
    }

    public static func abandonment<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "A half that is dropped gives up, as with `close`.")
        guard let pair = await open(make) else { return broken("make") }
        var reader = pair.second.reader
        let (result, _) = await alongside(&reader, pair.first) { (d: consuming Stream.Duplex<R, W>) async -> Bool in
            await pause(milliseconds: 30)
            _ = consume d
            return true
        }
        await reader.close()
        await pair.second.writer.close()
        return spoiled(result) ?? given(up: result, traits: t, broken)
    }

    public static func concurrency<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "`concurrently` reads in a child task while its caller writes.")
        guard let pair = await open(make) else { return broken("make") }
        let sent = pattern(min(300_000, t.volume))
        let other = detach(pair.second) { (d: consuming Stream.Duplex<R, W>) async -> Bool in
            let (got, ok) = await d.concurrently(reading: { await collect(&$0) }, writing: { await finish($0, sending: sent) == nil })
            if case .end(let b) = got { return ok && b == sent }
            return false
        }
        let (got, ok) = await pair.first.concurrently(reading: { await collect(&$0) }, writing: { await finish($0, sending: sent) == nil })
        if let spoiled = spoiled(got) { return spoiled }
        guard await other.value, ok, case .end(let b) = got, b == sent else { return broken("bytes differ or a throw") }
        return nil
    }

    public static func session<R, W, E: Swift.Error>(of make: @escaping @Sendable () async throws(E) -> Pair<R, W>, traits t: Traits<R, W>) async -> Violation?
    where R: Stream.Reader & ~Copyable & Sendable, W: Stream.Writer & ~Copyable & Sendable, R.End == Void, W.End == Void {
        let broken = Violation.Law(law: "`session` cancels the waiting read when its body ends.")
        guard let pair = await open(make) else { return broken("make") }
        let second = pair.second
        let result = await pair.first.session(
            reading: { (r: inout R) async in _ = await collect(&r) },
            writing: { (w: consuming W) async -> Int in
                await w.close()
                return 7
            }
        )
        await second.close()
        return result == 7 ? nil : broken("wrong result")
    }
}
