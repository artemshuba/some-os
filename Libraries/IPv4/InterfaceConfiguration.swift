/// The fixed addresses of one network interface.
public struct InterfaceConfiguration: Equatable, Sendable {
    /// The interface's own Ethernet address.
    public let hardwareAddress: HardwareAddress

    /// The interface's own IPv4 address.
    public let address: IPv4Address

    /// The router that takes what is for hosts outside the subnet, or nil when there is none and
    /// nothing can be sent there.
    public let gateway: IPv4Address?

    /// The addresses reached without the router.
    let subnet: IPv4Subnet

    /// The configuration of an interface at `address`, whose first `prefixLength` bits every host on
    /// the link shares.
    ///
    /// Returns nil unless the hardware address is one station's, the address is one host's in the
    /// subnet and the gateway is another's.
    public init?(
        hardwareAddress: HardwareAddress, address: IPv4Address, prefixLength: Int, gateway: IPv4Address? = nil
    ) {
        guard hardwareAddress.isStation,
            let subnet = IPv4Subnet(containing: address, prefixLength: prefixLength),
            subnet.containsHost(address)
        else {
            return nil
        }

        if let gateway {
            guard subnet.containsHost(gateway), gateway != address else {
                return nil
            }
        }

        self.hardwareAddress = hardwareAddress
        self.address = address
        self.gateway = gateway
        self.subnet = subnet
    }

    /// Whom on the link a packet for `destination` goes to: the host itself or the gateway. Nil when
    /// the destination is not another host, or no gateway leads to it.
    func nextHop(to destination: IPv4Address) -> IPv4Address? {
        guard destination.isHost, destination != address else {
            return nil
        }

        guard subnet.contains(destination) else {
            return gateway
        }

        return subnet.containsHost(destination) ? destination : nil
    }

    /// Whether `destination` is the broadcast address of the link or of the subnet.
    func isBroadcast(_ destination: IPv4Address) -> Bool {
        destination == .limitedBroadcast || destination == subnet.broadcast
    }

    /// Whether a datagram from another host may name `source` as its sender (RFC 1122, 3.2.1.3).
    func isSender(_ source: IPv4Address) -> Bool {
        guard source.isHost, source != address else {
            return false
        }

        return !subnet.contains(source) || subnet.containsHost(source)
    }
}
