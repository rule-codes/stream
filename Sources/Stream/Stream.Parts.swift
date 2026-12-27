public import Byte

extension Stream {

    public struct Parts: Sendable {

        var separators: Separators

        let empty: Fate

        let separator: Fate

        var ended = false

        var given = 0

        public init(separators: [[Byte]], empty: Fate = .kept, separator: Fate = .dropped) {
            self.separators = Separators(separators)
            self.empty = empty
            self.separator = separator
        }
    }
}

extension Stream.Parts {

    static func copy(_ bytes: Span<Byte>) -> [Byte] { bytes.withUnsafeBufferPointer { unsafe Array($0) } }

    mutating func step(_ input: Span<Byte>, from offset: Int) -> Stream.Decoded<Stream.Part> {
        let rest = input.extracting(droppingFirst: offset)
        guard let found = separators.first(in: rest, ended: ended) else {
            guard ended, !rest.isEmpty else { return .more(consumed: offset) }
            separators.searched = 0
            return .message(Stream.Part(Self.copy(rest), separator: nil), consumed: input.count)
        }
        let end = offset + found.end
        if found.start == 0, empty == .dropped { return .skipped(consumed: end) }
        let bytes = rest.extracting(first: separator == .kept ? found.end : found.start)
        return .message(Stream.Part(Self.copy(bytes), separator: found.separator), consumed: end)
    }
}

extension Stream.Parts: Stream.Decoder {

    public mutating func decode(_ input: Span<Byte>) -> sending Stream.Decoded<Stream.Part> {
        let offset = min(given, input.count)
        given = 0
        return step(input, from: offset)
    }

    public mutating func end(_ rest: Span<Byte>) -> sending Stream.Part? {
        ended = true
        while true {
            switch step(rest, from: given) {
            case .message(let part, let consumed):
                given = consumed
                return part

            case .skipped(let consumed): given = consumed
            case .more: return nil
            }
        }
    }
}
