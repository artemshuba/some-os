import someOS

/// The stream an event is about: the place of its connection in the table, and how many streams have
/// had that place. A late event of a stream that is over finds a later generation, and nothing happens.
struct StreamTag: Equatable, Transferable, BitwiseCopyable {
    let place: Int
    let generation: UInt32
}
