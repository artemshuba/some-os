/// A port that takes connections.
struct Listener {
    let port: UInt16

    /// How many places the connections to the port may hold at once.
    var connectionLimit: Int

    /// How many places they hold, from the SYN until the place is free again.
    var connectionCount: Int

    /// The connections that wait to be accepted, the oldest first.
    var arrivals = SlotLinks.List()
}
