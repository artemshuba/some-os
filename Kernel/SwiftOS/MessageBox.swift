/// A message on its way: the kernel's channel queues the box, which holds the value moved into it.
///
/// Made at kernel depth, so it lives in the kernel's heap, never in the sending domain's arena.
/// The channel holds it only as an object; ``messageType`` lets the kernel check that a channel's
/// boxes are all of its message type, which is what makes the receiver's downcast valid.
package final class MessageBox<Message: Transferable & ~Copyable> {
    /// The value, until the receiver takes it.
    package var message: Message?

    /// The token of this box type, which a channel records when it is made.
    package static var messageType: ObjectIdentifier {
        ObjectIdentifier(MessageBox<Message>.self)
    }

    package init(_ message: consuming Message) {
        self.message = consume message
    }
}
