/// The two halves of one network interface (virtio 1.3, 5.1.2).
public enum NetworkQueue: Sendable {
    case receive
    case transmit
}
