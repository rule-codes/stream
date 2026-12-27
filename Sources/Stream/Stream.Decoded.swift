extension Stream {

    @frozen
    public enum Decoded<Message: ~Copyable>: ~Copyable {

        case message(Message, consumed: Int)

        case more(consumed: Int)

        case skipped(consumed: Int)
    }
}

extension Stream.Decoded: Copyable where Message: Copyable {}

extension Stream.Decoded: Sendable where Message: Sendable & ~Copyable {}

extension Stream.Decoded: Swift.Equatable where Message: Swift.Equatable {}

extension Stream.Decoded: Swift.Hashable where Message: Swift.Hashable {}

extension Stream.Decoded where Message: ~Copyable {

    var consumed: Int {
        switch self {
        case .message(_, let consumed): consumed
        case .more(let consumed): consumed
        case .skipped(let consumed): consumed
        }
    }
}
