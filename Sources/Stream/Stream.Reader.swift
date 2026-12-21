public import Byte
internal import _Concurrency

extension Stream {

    public protocol Reader: ~Copyable, ~Escapable {

        associatedtype Failure: Swift::Error

        associatedtype End = Void

        mutating func read(into output: inout OutputSpan<Byte>) async throws(Failure) -> End?

        consuming func close() async
    }
}
