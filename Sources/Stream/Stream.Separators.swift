import Byte

extension Stream {

    struct Separators: Sendable {

        let all: [[Byte]]

        let heads: SIMD4<UInt64>

        var searched = 0

        init(_ all: [[Byte]]) {
            precondition(!all.isEmpty && all.allSatisfy { !$0.isEmpty })
            self.all = all.sorted { $0.count > $1.count }
            heads = all.reduce(into: SIMD4()) { heads, separator in
                let head = UInt8(bitPattern: separator[0])
                heads[Int(head >> 6)] |= 1 << UInt64(head & 63)
            }
        }
    }
}

extension Stream.Separators {

    mutating func first(in input: Span<Byte>, ended: Bool) -> (start: Int, separator: [Byte])? {
        for start in searched..<input.count {
            let byte = UInt8(bitPattern: input[start])
            guard heads[Int(byte >> 6)] & 1 << UInt64(byte & 63) != 0 else { continue }
            for separator in all where separator[0] == input[start] {
                let room = min(separator.count, input.count - start)
                guard (1..<room).allSatisfy({ separator[$0] == input[start + $0] }) else { continue }
                if room == separator.count {
                    searched = 0
                    return (start, separator)
                }
                guard ended else {
                    searched = start
                    return nil
                }
            }
        }
        searched = input.count
        return nil
    }
}
