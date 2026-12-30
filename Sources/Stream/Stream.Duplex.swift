internal import _Concurrency

extension Stream {

    @frozen
    public struct Duplex<Reader: Stream.Reader & ~Copyable, Writer: Stream.Writer & ~Copyable>: ~Copyable {

        public var reader: Reader

        public var writer: Writer

        @inlinable
        public init(reader: consuming Reader, writer: consuming Writer) {
            self.reader = reader
            self.writer = writer
        }
    }
}

extension Stream.Duplex: Sendable where Reader: Sendable & ~Copyable, Writer: Sendable & ~Copyable {}

extension Stream.Duplex where Reader: Sendable & ~Copyable, Writer: ~Copyable {

    @inlinable
    public consuming func concurrently<Read: Sendable, Written>(
        reading: @Sendable (inout Reader) async -> Read,
        writing: (consuming Writer) async -> Written
    ) async -> (Read, Written) {
        var reader = self.reader
        async let read = reading(&reader)
        let written = await writing(self.writer)
        return (await read, written)
    }

    @inlinable
    public consuming func session<Result>(
        reading: @Sendable (inout Reader) async -> Void,
        writing body: (consuming Writer) async -> Result
    ) async -> Result {
        var reader = self.reader
        async let _ = reading(&reader)
        return await body(self.writer)
    }
}

extension Stream.Duplex where Reader: ~Copyable, Writer: ~Copyable {

    @inlinable
    public consuming func close() async {
        await writer.close()
        await reader.close()
    }
}

extension Stream.Duplex: Swift.Equatable where Reader: Swift.Equatable, Writer: Swift.Equatable {}
extension Stream.Duplex: Swift.Hashable where Reader: Swift.Hashable, Writer: Swift.Hashable {}
