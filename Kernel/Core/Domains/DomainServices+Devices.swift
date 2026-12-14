import Support
import SwiftOS

extension DomainServices {
    /// A capability over `window`'s registers held by `holder`, minted by the kernel as part of its
    /// grant.
    static func mintRegisters(over window: DeviceWindow, heldBy holder: SlotHolder) -> DeviceRegisters {
        let slot = TypedDomain.asKernel { DomainRegistry.mintForGrant(.registers(window), heldBy: holder) }
        return DeviceRegisters(slot: SlotName(slot), base: window.base, byteCount: window.byteCount)
    }

    /// A capability over `line`'s interrupts held by `holder`, minted by the kernel as part of its
    /// grant.
    static func mintInterrupt(of line: DeviceLine, heldBy holder: SlotHolder) -> DeviceInterrupt {
        let slot = TypedDomain.asKernel { DomainRegistry.mintForGrant(.interrupt(line), heldBy: holder) }
        return DeviceInterrupt(slot: SlotName(slot))
    }

    // MARK: - KernelServices

    func armInterrupt(_ slot: SlotName) -> Bool {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .interrupt(let line)? = DomainRegistry.content(of: SlotID(slot), heldBy: actor) else {
                return false
            }

            line.arm()
            return true
        }
    }

    func takeInterrupt(_ slot: SlotName) -> InterruptTake {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .interrupt(let line)? = DomainRegistry.content(of: SlotID(slot), heldBy: actor) else {
                return .closed
            }

            return line.take() ? .fired : .waiting
        }
    }
}
