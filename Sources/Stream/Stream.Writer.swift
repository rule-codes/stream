public import Byte

#if !hasFeature(Embedded)

    extension Stream {

        public protocol Writer: ~Copyable, ~Escapable {

            associatedtype Failure: Swift::Error

            associatedtype End = Void

            mutating func write(_ bytes: Span<Byte>) async throws(Failure)

            consuming func finish(_ bytes: Span<Byte>, _ end: End) async throws(Failure)

            consuming func close() async
        }
    }

    extension Stream.Writer where Self: ~Copyable & ~Escapable, End == Void {

        @inlinable
        public consuming func finish() async throws(Failure) {
            try await finish(Span(), ())
        }
    }

#endif
