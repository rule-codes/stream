import Byte
import Iterator

extension Stream.Messages where Below: ~Copyable, Decoder: ~Copyable {

    enum State {
        case open, drained, ended

        case broken(Decoder.Failure)
    }
}
