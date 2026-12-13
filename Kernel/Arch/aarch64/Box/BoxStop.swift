import Support

/// Why a box stopped running and its thread got the CPU back.
public enum BoxStop {
    /// The box made a call of the trap interface: its number and arguments are in its registers.
    case call

    /// An interrupt came while the box ran. It has been served by the time the thread sees this;
    /// the box resumes as it was.
    case interrupt

    /// The box did something the CPU stopped it for.
    case fault(BoxFault)
}
