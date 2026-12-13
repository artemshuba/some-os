import Support

/// A message on its way through a channel: its box, and the slots of the capabilities it carries,
/// which the kernel holds until the message is received.
struct Envelope {
    /// The box the sender moved its message into (SwiftOS's `MessageBox`).
    let box: AnyObject

    /// The slots of the capabilities in the message, in order.
    let slots: [SlotID]
}
