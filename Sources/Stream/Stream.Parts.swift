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

    mutating func step(_ input: Span<Byte>) -> Stream.Decoded<Stream.Part> {
        guard let found = separators.first(in: input, ended: ended) else {
            guard ended, !input.isEmpty else { return .more(consumed: 0) }
            separators.searched = 0
            return .message(Stream.Part(Self.copy(input), separator: nil), consumed: input.count)
        }
        let end = found.start + found.separator.count
        if found.start == 0, empty == .dropped { return .skipped(consumed: end) }
        let bytes = input.extracting(..<(separator == .kept ? end : found.start))
        return .message(Stream.Part(Self.copy(bytes), separator: found.separator), consumed: end)
    }
}

extension Stream.Parts: Stream.Decoder {

    public mutating func decode(_ input: Span<Byte>) -> sending Stream.Decoded<Stream.Part> {
        let before = given
        given = 0
        return switch step(input.extracting(before...)) {
        case .message(let part, let consumed): .message(part, consumed: before + consumed)
        case .more(let consumed): .more(consumed: before + consumed)
        case .skipped(let consumed): .skipped(consumed: before + consumed)
        }
    }

    public mutating func end(_ rest: Span<Byte>) -> sending Stream.Part? {
        ended = true
        while true {
            switch step(rest.extracting(given...)) {
            case .message(let part, let consumed):
                given += consumed
                return part

            case .skipped(let consumed): given += consumed
            case .more: return nil
            }
        }
    }
}
