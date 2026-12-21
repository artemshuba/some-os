import someOS

/// The allowance that the echo's streams share. A grant is only lent, and the tasks of the streams
/// outlive no borrow of it.
final class EchoPages: Sendable {
    let allowance: PageAllowance

    init(_ allowance: borrowing PageAllowance) throws(PageError) {
        self.allowance = try allowance.duplicate()
    }
}
