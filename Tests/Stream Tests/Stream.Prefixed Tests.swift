import Stream
import Stream_Test_Support
import Testing

@Suite struct `Stream.Prefixed Tests` {

    @Test func `closing a prefixed reader closes the reader below, also with the prefix unread`() async {
        let below = Door.Count()
        await Stream.Prefixed(Stream.Laws.bytes(1, 2)[...], Door(count: below)).close()
        #expect(below.value == 1)
    }
}
