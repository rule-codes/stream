import Byte
import Standard_Library_Extensions_Test_Support
import Stream
import Stream_Test_Support
import Testing

private typealias Make = @Sendable () async throws(Never) -> Stream.Laws.Pair<Faulty.Reader, Faulty.Writer>

private typealias Law = @Sendable (@escaping Make, Stream.Laws.Traits<Faulty.Reader, Faulty.Writer>) async -> Stream.Laws.Violation?

private func broken(_ violation: Stream.Laws.Violation?, _ law: String) {
    #expect(violation?.law == law, "found: \(violation?.found ?? "nothing")")
}

private func faulty(_ fault: Faulty.Fault, capacity: Cardinal = 64) -> Make {
    { () throws(Never) in Faulty.pair(fault, capacity: capacity) }
}

@Suite(.hang) struct `Stream.Laws Tests` {

    @Test func `order reports a stream that turns each write around`() async {
        broken(await Stream.Laws.order(of: faulty(.reversed), traits: Faulty.traits), "Bytes arrive in the order in which they were written.")
    }

    @Test func `emptiness reports a read that gives nothing and no end`() async {
        broken(
            await Stream.Laws.emptiness(of: faulty(.emptyRead), traits: Faulty.traits),
            "An empty write does nothing, and a read never gives zero bytes without the end."
        )
    }

    @Test func `completion reports a finish that drops its bytes`() async {
        broken(await Stream.Laws.completion(of: faulty(.finishDrops), traits: Faulty.traits), "`finish` with bytes gives those bytes, then the end.")
    }

    @Test func `end reports a read after the end that throws`() async {
        broken(
            await Stream.Laws.end(of: faulty(.forgetsEnd), traits: Faulty.traits),
            "The clean end is a value, and it stays: after it, every read gives the end again."
        )
    }

    @Test func `independence reports a finish that ends both directions`() async {
        broken(await Stream.Laws.independence(of: faulty(.finishEndsBoth), traits: Faulty.traits), "`finish` ends one direction; the other stays open.")
    }

    @Test func `reading reports a cancelled read that returns`() async {
        broken(await Stream.Laws.reading(of: faulty(.swallowsCancel), traits: Faulty.traits), "A cancelled read throws and loses no byte: the next read gives it.")
    }

    @Test func `writing reports a write that does not wait`() async {
        broken(
            await Stream.Laws.writing(of: faulty(.reversed, capacity: 1_048_576), traits: Faulty.traits),
            "A write waits when the other side does not read, and goes on when it reads."
        )
    }

    @Test func `interruption reports a cancelled write whose bytes are not a prefix`() async {
        broken(
            await Stream.Laws.interruption(of: faulty(.reversed), traits: Faulty.traits),
            "A cancelled write throws `.cancelled`, and what arrived is a prefix of its bytes; after it, the writer can only be closed."
        )
    }

    @Test func `waking reports a close that reads as a clean end`() async {
        broken(await Stream.Laws.waking(of: faulty(.cutAsEnd), traits: Faulty.traits), "A close wakes the reader on the other side.")
    }

    @Test func `refusal reports a refused write that is not closed`() async {
        broken(await Stream.Laws.refusal(of: faulty(.closedAsCut), traits: Faulty.traits), "A closed reader makes a later write on the other side throw.")
    }

    @Test func `desertion reports a waiting write that is not closed`() async {
        broken(
            await Stream.Laws.desertion(of: faulty(.closedAsCut), traits: Faulty.traits),
            "A write that waits throws `.closed` when the other side is dropped."
        )
    }

    @Test func `simultaneity reports a stream that cannot write while it reads`() async {
        broken(await Stream.Laws.simultaneity(of: faulty(.halfDuplex), traits: Faulty.traits), "Both directions move bytes at the same time.")
    }

    @Test func `room reports a read that needs room for two bytes`() async {
        broken(await Stream.Laws.room(of: faulty(.needsRoom, capacity: 1024), traits: Faulty.traits), "A read with room for one byte gives one byte.")
    }

    @Test func `cut reports a cut that reads as a clean end`() async {
        broken(await Stream.Laws.cut(of: faulty(.cutAsEnd), traits: Faulty.traits), "A direction that is cut throws; it never looks like a clean end.")
    }

    @Test func `abandonment reports a drop that reads as a clean end`() async {
        broken(await Stream.Laws.abandonment(of: faulty(.cutAsEnd), traits: Faulty.traits), "A half that is dropped gives up, as with `close`.")
    }

    @Test func `a read that throws after it wrote is reported`() async {
        broken(await Stream.Laws.cut(of: faulty(.spoils), traits: Faulty.traits), "A read that throws has written no byte into its output.")
    }

    @Test func `concurrency reports a stream whose write waits for its own read`() async {
        let make = faulty(.waitsForReader)
        broken(await Stream.Laws.watch(milliseconds: 500) { await Stream.Laws.concurrency(of: make, traits: Faulty.traits) }, "Every operation ends.")
    }

    @Test func `session reports a read that does not end when cancelled`() async {
        let make = faulty(.deaf)
        broken(await Stream.Laws.watch(milliseconds: 500) { await Stream.Laws.session(of: make, traits: Faulty.traits) }, "Every operation ends.")
    }

    @Test func `the pattern's copied blocks hold the bytes of its formula`() {
        let pattern = Stream.Laws.pattern(200_000, seed: 17)
        #expect(pattern.count == 200_000)
        let wrong = pattern.indices.first { index in
            let mixed = (index &* 17 &+ index) >> 8
            return pattern[index] != Byte(bitPattern: UInt8(truncatingIfNeeded: mixed &+ index))
        }
        #expect(wrong == nil)
    }
}
