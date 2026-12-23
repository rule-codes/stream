public import Byte

extension Stream {

    public struct Lines<Value: ~Copyable, Failure: Swift::Error>: Sendable {

        let parse: @Sendable (Span<Byte>) throws(Failure) -> sending Value

        var separators = Separators([[Byte(bitPattern: 0x0A)], [Byte(bitPattern: 0x0D), Byte(bitPattern: 0x0A)]])

        public init(_ parse: @escaping @Sendable (Span<Byte>) throws(Failure) -> sending Value) { self.parse = parse }
    }
}

extension Stream.Lines where Value: ~Copyable {

    static func content(of line: Span<Byte>) -> Range<Int> {
        guard let last = line.indices.last, line[last] == Byte(bitPattern: 0x0D) else { return line.indices }
        return 0..<last
    }
}

extension Stream.Lines: Stream.Decoder where Value: ~Copyable {

    public typealias Message = Result<Value, Failure>

    public mutating func decode(_ input: Span<Byte>) throws(Failure) -> sending Stream.Decoded<Result<Value, Failure>> {
        guard let found = separators.first(in: input, ended: false) else { return .more(consumed: 0) }
        let end = found.start + found.separator.count
        guard found.start > 0 else { return .skipped(consumed: end) }
        let message: Result<Value, Failure>
        do throws(Failure) { message = .success(try parse(input.extracting(..<found.start))) } catch { message = .failure(error) }
        return .message(message, consumed: end)
    }

    public mutating func end(_ rest: Span<Byte>) throws(Failure) -> sending Result<Value, Failure>? {
        separators.searched = 0
        let content = Self.content(of: rest)
        guard !content.isEmpty else { return nil }
        return .success(try parse(rest.extracting(content)))
    }
}
