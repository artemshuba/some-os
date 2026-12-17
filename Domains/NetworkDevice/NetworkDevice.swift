import Ethernet
import NetworkLink
import someOS

/// One task per posted receive slot, plus the root task for ordered transmission.
/// The root's end tears down blocked readers and resets all outstanding requests.
public enum NetworkDevice: DomainProgram {
    public static let name: StaticString = "network"
    public static let receiveCount = 8
    public static let deliveryCount = 4

    public static func run(_ grant: borrowing NetworkGrant) async {
        guard let device = try? await grant.device.receive(),
            let address = try? device.networkAddress(),
            let output = try? grant.output.duplicate(),
            let delivery = try? grant.delivery.duplicate(),
            let dma = try? grant.dma.duplicate()
        else { return }

        let adapter = Adapter(device: device, address: address, dma: dma, delivery: delivery, output: output)
        guard let ready = await adapter.start() else { return }

        do throws(ChannelError) {
            try await grant.reports.send(ready)

            while true {
                let frame = try await grant.input.receive()
                guard let report = await adapter.transmit(frame) else { return }
                try await grant.reports.send(report)
            }
        } catch {
            return
        }
    }
}
