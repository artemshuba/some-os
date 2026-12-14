import Support
import SwiftOS

extension DomainServices {
    /// A capability over `port`'s device held by `holder`, minted by the kernel as part of its grant.
    static func mintVirtio(over port: VirtioPort, heldBy holder: SlotHolder) -> VirtioDevice {
        let slot = TypedDomain.asKernel { DomainRegistry.mintForGrant(.virtio(port), heldBy: holder) }
        return VirtioDevice(slot: SlotName(slot))
    }

    // MARK: - KernelServices

    func submit(_ buffer: SlotName, to device: SlotName, deviceWrites: Bool) throws(VirtioError) -> UInt64 {
        let actor = TypedDomain.actingHolder

        return try TypedDomain.asKernel { () throws(VirtioError) in
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor),
                case .buffer(let frames)? = DomainRegistry.content(of: SlotID(buffer), heldBy: actor)
            else {
                throw .closed
            }

            guard let number = port.submit(frames, of: SlotID(buffer), heldBy: actor, deviceWrites: deviceWrites)
            else {
                throw .queueFull
            }

            return number
        }
    }

    func collect(_ request: UInt64, from device: SlotName) -> VirtioCollect {
        let actor = TypedDomain.actingHolder

        return TypedDomain.asKernel {
            guard case .virtio(let port)? = DomainRegistry.content(of: SlotID(device), heldBy: actor) else {
                return .closed
            }

            return port.collect(request, for: actor)
        }
    }
}
