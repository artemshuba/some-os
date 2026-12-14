// The standard library's plain data that messages carry most often.

extension Int: Transferable {}

extension UInt: Transferable {}

extension Int64: Transferable {}

extension UInt64: Transferable {}

extension UInt8: Transferable {}

extension Bool: Transferable {}

/// A value that may be absent carries the capabilities of its value when present: a request's
/// buffer, which a request that moves no bytes has not.
extension Optional: Transferable where Wrapped: Transferable & ~Copyable {
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { value, visit in
            switch value {
            case .some(let wrapped):
                Wrapped.transferWitness.visitSlots(wrapped, visit)
            case .none:
                break
            }
        }
    }
}
