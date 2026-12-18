/// When a disk the kernel asks to leave early does so, on purpose: around one of its clients'
/// requests, counted from one. Its clients must find their answers' channels closed, and its device
/// reset, however far the request got.
public enum DiskDeparture: Equatable, Sendable {
    /// Before it receives the request, which waits in its channel.
    case beforeReceiving(request: Int)

    /// After it receives the request, before it serves it.
    case afterReceiving(request: Int)

    /// After its device did the request, before it answers it.
    case afterServing(request: Int)
}
