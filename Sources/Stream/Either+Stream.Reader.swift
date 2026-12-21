public import Byte
public import Either

#if !hasFeature(Embedded)

    extension Either: Stream.Reader
    where Left: Stream.Reader & ~Copyable, Right: Stream.Reader & ~Copyable, Left.End == Right.End {
        @inlinable
        public mutating func read(
            into output: inout OutputSpan<Byte>
        ) async throws(Either<
            Left.Failure, Right.Failure
        >) -> Left.End? {
            switch consume self {
            case .left(var stream):
                do throws(Left.Failure) {
                    let end = try await stream.read(into: &output)
                    self = .left(stream)
                    return end
                } catch {
                    self = .left(stream)
                    throw .left(error)
                }

            case .right(var stream):
                do throws(Right.Failure) {
                    let end = try await stream.read(into: &output)
                    self = .right(stream)
                    return end
                } catch {
                    self = .right(stream)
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
