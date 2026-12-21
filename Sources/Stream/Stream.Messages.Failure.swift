#if !hasFeature(Embedded)

    extension Stream.Messages where Below: ~Copyable, Decoder: ~Copyable {

        public enum Failure: Swift::Error {

            case below(Below.Failure)

            case message(Decoder.Failure)

            case limit
        }
    }

#endif
