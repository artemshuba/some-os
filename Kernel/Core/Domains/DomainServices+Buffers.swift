import Support
import SwiftOS

extension DomainServices {
    /// A capability over `account` held by `holder`, minted by the kernel as part of its grant.
    static func mintAllowance(over account: PageAccount, heldBy holder: SlotHolder) -> PageAllowance {
        let slot = TypedDomain.asKernel { DomainRegistry.mintForGrant(.allowance(account), heldBy: holder) }
        return PageAllowance(slot: SlotName(slot))
    }

    /// The kernel's record of the frames of `buffer`, which the kernel holds; nil when it does not.
    static func frames(of buffer: borrowing PageBuffer) -> BufferFrames? {
        TypedDomain.asKernel {
            guard case .buffer(let frames)? = DomainRegistry.content(of: SlotID(buffer.slot), heldBy: .kernel) else {
                return nil
            }

            return frames
        }
    }

    // MARK: - KernelServices

    func takePages(_ pageCount: Int, from allowance: SlotName) throws(PageError) -> (
        slot: SlotName, base: UInt, byteCount: Int
    ) {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(PageError) in
            guard case .allowance(let account)? = DomainRegistry.content(of: SlotID(allowance), heldBy: actor) else {
                throw .closed
            }

            let frames = try account.takeBuffer(pages: pageCount)

            guard let slot = DomainRegistry.mint(.buffer(frames), heldBy: actor) else {
                frames.release()
                throw .outOfSlots
            }

            return (SlotName(slot), frames.start, frames.byteCount)
        }
    }

    func duplicateAllowance(_ allowance: SlotName) throws(PageError) -> SlotName {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(PageError) in
            guard case .allowance(let account)? = DomainRegistry.content(of: SlotID(allowance), heldBy: actor) else {
                throw .closed
            }

            guard let duplicate = DomainRegistry.mint(.allowance(account), heldBy: actor) else {
                throw .outOfSlots
            }

            return SlotName(duplicate)
        }
    }
}
