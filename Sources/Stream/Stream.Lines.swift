public import Byte

extension Stream {

    public struct Lines<Value: ~Copyable, Failure: Swift::Error>: Sendable {

        let parse: @Sendable (Span<Byte>) throws(Failure) -> sending Value

        var searched = 0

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
        guard let feed = (searched..<input.count).first(where: { input[$0] == Byte(bitPattern: 0x0A) }) else {
            searched = input.count
            return .more(consumed: 0)
        }
        searched = 0
        let content = Self.content(of: input.extracting(..<feed))
        guard !content.isEmpty else { return .skipped(consumed: feed + 1) }
        let message: Result<Value, Failure>
        do throws(Failure) { message = .success(try parse(input.extracting(content))) } catch { message = .failure(error) }
        return .message(message, consumed: feed + 1)
    }

    public mutating func end(_ rest: Span<Byte>) throws(Failure) -> sending Result<Value, Failure>? {
        searched = 0
        let content = Self.content(of: rest)
        guard !content.isEmpty else { return nil }
        return .success(try parse(rest.extracting(content)))
    }
}
