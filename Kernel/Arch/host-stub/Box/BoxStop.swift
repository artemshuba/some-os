import Support

/// The stub of `BoxStop` (`Kernel/Arch/aarch64/Box/BoxStop.swift`): its public interface, which
/// runs nothing. The check of the hosted seam builds against it; see that file for what each
/// member means.
public enum BoxStop {
    case call
    case interrupt
    case fault(BoxFault)
}
