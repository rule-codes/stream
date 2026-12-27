import Byte
import Iterator
import Stream
import Stream_Test_Support
import Testing

private struct Cuts: Stream.Reader, Sendable {

    var pieces: ArraySlice<[Byte]>

    init(_ input: [Byte], after mask: Int) {
        var pieces: [[Byte]] = []
        var open: [Byte] = []
        for (index, byte) in input.enumerated() {
            open.append(byte)
            guard mask >> index & 1 == 1 else { continue }
            pieces.append(open)
            open = []
        }
        if !open.isEmpty { pieces.append(open) }
        self.pieces = pieces[...]
    }

    mutating func read(into output: inout OutputSpan<Byte>) async throws(Never) -> Void? {
        guard let piece = pieces.popFirst() else { return () }
        for byte in piece { output.append(byte) }
        return nil
    }

    consuming func close() async {}
}

private func text(_ text: StaticString) -> [Byte] {
    text.withUTF8Buffer { unsafe $0.map { Byte(bitPattern: $0) } }
}

private func parts(_ input: [Byte], after mask: Int = 0, _ decoder: Stream.Parts) async throws -> [Stream.Part] {
    var messages = Stream.Messages(Cuts(input, after: mask), decoder, limit: 64)
    var parts: [Stream.Part] = []
    while let part = try await messages.next() { parts.append(part) }
    return parts
}

private func model(_ input: [Byte], _ separators: [[Byte]]) -> [Stream.Part] {
    var parts: [Stream.Part] = []
    var open: [Byte] = []
    var index = 0
    while index < input.count {
        let found = separators.filter { input[index...].starts(with: $0) }.max { $0.count < $1.count }
        if let found {
            parts.append(Stream.Part(open, separator: found))
            open = []
            index += found.count
        } else {
            open.append(input[index])
            index += 1
        }
    }
    return open.isEmpty ? parts : parts + [Stream.Part(open, separator: nil)]
}

private let zero = Stream.Laws.bytes(0)

private let ends = [text("\n"), text("\r"), text("\r\n")]

@Suite struct `Stream.Parts Tests` {

    @Test func `a separator is one byte or several`() async throws {
        #expect(try await parts(text("a b") + zero + text("c\n") + zero, Stream.Parts(separators: [zero])).map(\.bytes) == [text("a b"), text("c\n")])
        #expect(try await parts(text("a\nb\n\nc"), Stream.Parts(separators: [text("\n\n")])).map(\.bytes) == [text("a\nb"), text("c")])
    }

    @Test func `of several separators the longest match comes first, in any order given`() async throws {
        for separators in [ends, ends.reversed()] {
            let got = try await parts(text("a\r\nb\rc\nd\n\r"), Stream.Parts(separators: separators))
            #expect(got.map(\.bytes) == [text("a"), text("b"), text("c"), text("d"), []])
            #expect(got.map(\.separator) == [text("\r\n"), text("\r"), text("\n"), text("\n"), text("\r")])
        }
    }

    @Test(arguments: [[], [""]] as [[String]])
    func `without a separator that has a byte the whole input is one part`(names: [String]) async throws {
        let separators = names.map { [Byte](utf8: $0) }
        #expect(try await parts(text("a\nb"), after: 0b1, Stream.Parts(separators: separators)) == [Stream.Part(text("a\nb"), separator: nil)])
        #expect(try await parts(text("a\nb"), Stream.Parts(separators: separators + [text("\n")])).map(\.bytes) == [text("a"), text("b")])
    }

    @Test func `an input shorter than what was searched or given before holds nothing new`() {
        let input = text("ab\ncd")
        var searched = Stream.Parts(separators: [text("\r\n")])
        #expect(searched.decode(input.span) == .more(consumed: 0))
        #expect(searched.decode(input.span.extracting(first: 1)) == .more(consumed: 0))
        var given = Stream.Parts(separators: [text("\n")])
        #expect(given.end(input.span) == Stream.Part(text("ab"), separator: text("\n")))
        #expect(given.end(input.span.extracting(first: 1)) == nil)
        #expect(given.decode(input.span.extracting(first: 1)) == .more(consumed: 1))
        var lines = Stream.Lines<Int, Never> { $0.count }
        #expect(lines.decode(input.span.extracting(first: 2)) == .more(consumed: 0))
        #expect(lines.decode(input.span.extracting(first: 1)) == .more(consumed: 0))
    }

    @Test func `empty parts are kept or dropped`() async throws {
        let input = text("\na\n\nb\n\n")
        #expect(try await parts(input, Stream.Parts(separators: [text("\n")], empty: .kept)).map(\.bytes) == [[], text("a"), [], text("b"), []])
        #expect(try await parts(input, Stream.Parts(separators: [text("\n")], empty: .dropped)).map(\.bytes) == [text("a"), text("b")])
        #expect(try await parts(input, Stream.Parts(separators: [text("\n")], empty: .dropped, separator: .kept)).map(\.bytes) == [text("a\n"), text("b\n")])
    }

    @Test func `the separator stays in the part or is left out`() async throws {
        let input = text("a\r\n\nb")
        #expect(try await parts(input, Stream.Parts(separators: ends, separator: .kept)).map(\.bytes) == [text("a\r\n"), text("\n"), text("b")])
        #expect(try await parts(input, Stream.Parts(separators: ends, separator: .dropped)).map(\.bytes) == [text("a"), [], text("b")])
    }

    @Test func `the last part says whether the input ended with a separator`() async throws {
        let lines = Stream.Parts(separators: ends)
        #expect(try await parts(text("a\nb"), lines).last == Stream.Part(text("b"), separator: nil))
        #expect(try await parts(text("a\nb\n"), lines).last == Stream.Part(text("b"), separator: text("\n")))
        #expect(try await parts(text("a\nb\r"), lines).last == Stream.Part(text("b"), separator: text("\r")))
        #expect(try await parts([], lines).isEmpty)
    }

    @Test func `a separator cut by the edge of a read is one separator`() async throws {
        let got = try await parts(text("a\r\nb"), after: 0b10, Stream.Parts(separators: ends))
        #expect(got == [Stream.Part(text("a"), separator: text("\r\n")), Stream.Part(text("b"), separator: nil)])
    }

    @Test func `a separator that the end cuts off leaves every part before it`() async throws {
        let decoder = Stream.Parts(separators: [text("-"), text("--\r\n")])
        let got = try await parts(text("a--\r"), decoder)
        #expect(got == [Stream.Part(text("a"), separator: text("-")), Stream.Part([], separator: text("-")), Stream.Part(text("\r"), separator: nil)])
        #expect(try await parts(text("a--\r"), Stream.Parts(separators: [text("-"), text("--\r\n")], empty: .dropped)).map(\.bytes) == [text("a"), text("\r")])
    }

    @Test(arguments: [["a"], ["aa"], ["aba"], ["aab"], ["a", "ab"], ["a", "aab"], ["abab", "ba"], ["b", "aa", "abb"]] as [[String]])
    func `every way to cut every short input gives the same parts, also where a separator overlaps itself`(names: [String]) async throws {
        let separators = names.map { [Byte](utf8: $0) }
        let letters = text("ab")
        for count in 0...6 {
            for word in 0..<(1 << count) {
                let input = (0..<count).map { letters[word >> $0 & 1] }
                let expected = model(input, separators)
                let full = expected.filter { $0.bytes != [] }
                for mask in 0..<(1 << max(count - 1, 0)) {
                    let kept = try await parts(input, after: mask, Stream.Parts(separators: separators))
                    try #require(kept == expected, "\(input) cut by \(mask)")
                    let dropped = try await parts(input, after: mask, Stream.Parts(separators: separators, empty: .dropped))
                    try #require(dropped == full, "\(input) cut by \(mask)")
                }
            }
        }
    }

    @Test func `the parts keep the laws of a decoder`() async {
        let decoder = Stream.Parts(separators: [text("\r\n")], empty: .dropped)
        let example = (bytes: text("one\r\n"), message: Stream.Part(text("one"), separator: text("\r\n")))
        #expect(await Stream.Laws.pieces(of: decoder, [example, example]) == nil)
        #expect(await Stream.Laws.limit(of: decoder, example) == nil)
        #expect(await Stream.Laws.skipping(of: decoder, text("\r\n"), example) == nil)
        #expect(await Stream.Laws.surrender(of: decoder, example) == nil)
    }

    @Test func `a part longer than the limit is the failure limit`() async throws {
        let pair = Stream.Memory.pair()
        #expect(await Stream.Laws.finish(pair.first.writer, sending: text("ab\nabcdefgh\n")) == nil)
        var messages = Stream.Messages(pair.second.reader, Stream.Parts(separators: [text("\n")]), limit: 6)
        let first = try await messages.next()
        #expect(first?.bytes == text("ab"))
        do throws(Stream.Messages<Stream.Memory.Reader, Stream.Parts>.Failure) {
            _ = try await messages.next()
            Issue.record("a part over the limit came out")
        } catch {
            let limited = if case .limit = error { true } else { false }
            #expect(limited)
        }
    }

    @Test(arguments: [["\n"], ["\n", "\r", "\r\n"], ["aaab"]] as [[String]])
    func `a long part that arrives byte by byte is searched once`(names: [String]) {
        let input = [Byte](repeating: text("a")[0], count: 300_000)
        var parts = Stream.Parts(separators: names.map { [Byte](utf8: $0) })
        var lines = Stream.Lines<Int, Never> { $0.count }
        var early = 0
        for count in 1...input.count {
            if case .more = parts.decode(input.span.extracting(..<count)) {} else { early += 1 }
            if case .more = lines.decode(input.span.extracting(..<count)) {} else { early += 1 }
        }
        #expect(early == 0)
        #expect(parts.end(input.span) == Stream.Part(input, separator: nil))
    }
}
