public import Byte
internal import _Concurrency

extension Stream {

    public struct Prefixed<Below: Stream.Reader & ~Copyable>: ~Copyable {

        @usableFromInline var prefix: ArraySlice<Byte>

        @usableFromInline var below: Below

        @inlinable
        public init(_ prefix: ArraySlice<Byte>, _ below: consuming Below) {
            self.prefix = prefix
            self.below = below
        }
    }
}

extension Stream.Prefixed: Sendable where Below: Sendable & ~Copyable {}

extension Stream.Prefixed: Stream.Reader where Below: ~Copyable {

    @inlinable
    public mutating func read(into output: inout OutputSpan<Byte>) async throws(Below.Failure) -> Below.End? {
        guard !prefix.isEmpty else { return try await below.read(into: &output) }
        while !output.isFull, let byte = prefix.popFirst() { output.append(byte) }
        return nil
    }

    @inlinable
    public consuming func close() async { await below.close() }
}

extension Stream.Prefixed: Swift.Equatable where Below: Swift.Equatable {}
extension Stream.Prefixed: Swift.Hashable where Below: Swift.Hashable {}
