import Byte
import Iterator

#if !hasFeature(Embedded)

    extension Stream.Messages where Below: ~Copyable, Decoder: ~Copyable {

        enum State {
            case open, drained, ended

            case broken(Decoder.Failure)
        }
    }

#endif
