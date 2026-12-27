import Stream
import Testing

@Suite struct `Stream.Duplex Tests` {

    @Test func `closing a duplex closes its reader and its writer`() async {
        let (reader, writer) = (Door.Count(), Door.Count())
        await Stream.Duplex(reader: Door(count: reader), writer: Door(count: writer)).close()
        #expect(reader.value == 1)
        #expect(writer.value == 1)
    }
}
