/// What the interrupt handler served.
enum ServedInterrupt {
    /// A tick of the calling core's timer.
    case tick

    /// An interrupt of a line adopted for a driver domain, now disabled and recorded as pending.
    case deviceLine

    /// A signal between cores, or an interrupt withdrawn before it was acknowledged.
    case other
}
