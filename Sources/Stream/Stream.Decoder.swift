public import Byte

extension Stream {

    public protocol Decoder: ~Copyable {

        associatedtype Message: ~Copyable

        associatedtype Failure: Swift::Error

        mutating func decode(_ input: Span<Byte>) throws(Failure) -> sending Stream.Decoded<Message>

        mutating func end(_ rest: Span<Byte>) throws(Failure) -> sending Message?
    }
}
