public import Byte

extension Stream {

    public struct Lines<Value: ~Copyable, Failure: Swift::Error>: Sendable {

        let parse: @Sendable (Span<Byte>) throws(Failure) -> sending Value

        var separators = Separators.lines

        public init(_ parse: @escaping @Sendable (Span<Byte>) throws(Failure) -> sending Value) { self.parse = parse }
    }
}

extension Stream.Lines where Value: ~Copyable {

    static func isReturned(_ line: Span<Byte>) -> Bool {
        if let last = line.indices.last, line[last] == Byte(bitPattern: 0x0D) { return true }
        return false
    }
}

extension Stream.Lines: Stream.Decoder where Value: ~Copyable {

    public typealias Message = Result<Value, Failure>

    public mutating func decode(_ input: Span<Byte>) throws(Failure) -> sending Stream.Decoded<Result<Value, Failure>> {
        guard let found = separators.first(in: input, ended: false) else { return .more(consumed: 0) }
        guard found.start > 0 else { return .skipped(consumed: found.end) }
        let message: Result<Value, Failure>
        do throws(Failure) { message = .success(try parse(input.extracting(first: found.start))) } catch { message = .failure(error) }
        return .message(message, consumed: found.end)
    }

    public mutating func end(_ rest: Span<Byte>) throws(Failure) -> sending Result<Value, Failure>? {
        separators.searched = 0
        let content = rest.extracting(droppingLast: Self.isReturned(rest) ? 1 : 0)
        guard !content.isEmpty else { return nil }
        return .success(try parse(content))
    }
}
