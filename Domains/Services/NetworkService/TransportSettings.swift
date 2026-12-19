import TCP

/// What the service needs to take TCP connections. Without it the host answers ARP, ICMP Echo and UDP
/// alone.
public struct TransportSettings: Sendable {
    /// Keeps strangers from telling where the streams begin and which connections share a chain. Sixteen
    /// true random bytes, new for each life of the service.
    let secret: HashKey

    /// How many connections there can be, and what each holds. The memory is the service's own.
    let limits: TableLimits

    public init(secret: HashKey, limits: TableLimits) {
        self.secret = secret
        self.limits = limits
    }
}
