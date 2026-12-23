public import Byte

extension Stream {

    public struct Part: Hashable, Sendable {

        public let bytes: [Byte]

        public let separator: [Byte]?

        public init(_ bytes: [Byte], separator: [Byte]?) {
            self.bytes = bytes
            self.separator = separator
        }
    }
}
