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
