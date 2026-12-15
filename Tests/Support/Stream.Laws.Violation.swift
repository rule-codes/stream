public import Stream

extension Stream.Laws {

    public struct Violation: Hashable, Sendable, CustomStringConvertible {

        public let law: String

        public let found: String

        public var description: String { "\(law) Found: \(found)" }
    }
}

extension Stream.Laws.Violation {

    struct Law: Sendable {

        let law: String

        func callAsFunction(_ found: String) -> Stream.Laws.Violation { .init(law: law, found: found) }
    }
}
