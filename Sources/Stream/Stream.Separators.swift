import Byte

extension Stream {

    struct Separators: Sendable {

        let all: [[Byte]]

        let heads: SIMD4<UInt64>

        var searched = 0

        init(_ all: [[Byte]]) {
            self.all = all
            heads = all.reduce(into: SIMD4()) { heads, separator in
                guard let first = separator.first else { return }
                let head = UInt8(bitPattern: first)
                heads[Int(head >> 6)] |= 1 << UInt64(head & 63)
            }
        }
    }
}

extension Stream.Separators {

    static let lines = Self([[Byte(bitPattern: 0x0A)], [Byte(bitPattern: 0x0D), Byte(bitPattern: 0x0A)]])

    mutating func first(in input: Span<Byte>, ended: Bool) -> (start: Int, end: Int, separator: [Byte])? {
        for start in min(searched, input.count)..<input.count {
            let byte = UInt8(bitPattern: input[start])
            guard heads[Int(byte >> 6)] & 1 << UInt64(byte & 63) != 0 else { continue }
            var longest: [Byte]?
            for separator in all where !separator.isEmpty && separator[0] == input[start] {
                let room = min(separator.count, input.count - start)
                guard (1..<room).allSatisfy({ separator[$0] == input[start + $0] }) else { continue }
                if room < separator.count {
                    guard ended else {
                        searched = start
                        return nil
                    }
                } else if separator.count > longest?.count ?? 0 {
                    longest = separator
                }
            }
            if let longest {
                searched = 0
                return (start, start + longest.count, longest)
            }
        }
        searched = input.count
        return nil
    }
}
