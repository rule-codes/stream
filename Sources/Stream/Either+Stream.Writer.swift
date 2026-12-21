public import Byte
public import Either

#if !hasFeature(Embedded)

    extension Either: Stream.Writer
    where Left: Stream.Writer & ~Copyable, Right: Stream.Writer & ~Copyable, Left.End == Right.End {
        @inlinable
        public mutating func write(
            _ bytes: Span<Byte>
        ) async throws(Either<
            Left.Failure, Right.Failure
        >) {
            switch consume self {
            case .left(var stream):
                do throws(Left.Failure) {
                    try await stream.write(bytes)
                    self = .left(stream)
                } catch {
                    self = .left(stream)
                    throw .left(error)
                }

            case .right(var stream):
                do throws(Right.Failure) {
                    try await stream.write(bytes)
                    self = .right(stream)
                } catch {
                    self = .right(stream)
                    throw .right(error)
                }
            }
        }
        @inlinable
        public consuming func finish(
            _ bytes: Span<Byte>,
            _ end: Left.End
        ) async throws(Either<
            Left.Failure, Right.Failure
        >) {
            switch consume self {
            case .left(let stream):
                do throws(Left.Failure) { try await stream.finish(bytes, end) } catch {
                    throw .left(error)
                }

            case .right(let stream):
                do throws(Right.Failure) { try await stream.finish(bytes, end) } catch {
                    throw .right(error)
                }
            }
        }
        @inlinable
        public consuming func close() async {
            switch consume self {
            case .left(let stream): await stream.close()
            case .right(let stream): await stream.close()
            }
        }
    }

#endif
