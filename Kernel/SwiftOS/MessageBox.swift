/// A message on its way: the kernel's channel queues the box, which holds the value moved into it.
///
/// Made at kernel depth, so it lives in the kernel's heap, never in the sending domain's arena, and
/// only once the channel takes it; the kernel moves the message out of it for the receiver. So no
/// domain's frame ever holds one, and a domain's end, which frees its frames unreleased, leaks none.
/// The channel holds it only as an object; ``messageType`` lets the kernel check that a channel's
/// boxes are all of its message type, which is what makes the receiver's downcast valid.
package final class MessageBox<Message: Transferable & ~Copyable> {
    /// The value, until the receiver takes it.
    package var message: Message?

    /// The token of this box type, which a channel records when it is made.
    ///
    /// The address of the type's metadata, so two specializations of one message type must share
    /// it. They do: the kernel, its domains and SwiftOS are generated into one object (`Core.o`),
    /// where each specialization's metadata is made once. Domains compiled into objects of their
    /// own would need a token that does not depend on where the metadata lives.
    package static var messageType: ObjectIdentifier {
        ObjectIdentifier(MessageBox<Message>.self)
    }

    package init(_ message: consuming Message?) {
        self.message = consume message
    }
}
