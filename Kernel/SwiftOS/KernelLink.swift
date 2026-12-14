/// Where this module finds the kernel's services.
package enum KernelLink {
    /// The services; nil until the kernel installs them.
    ///
    /// The variable the compiler cannot see is safe, exempted by hand. Its discipline:
    ///
    /// - the kernel writes it once, through ``install(_:)``, in thread context, at boot, before it
    ///   makes any capability;
    /// - after that it is only read, in thread context, by capabilities' operations;
    /// - installation finishes before the kernel starts any other core. Readers on different
    ///   cores may overlap, and none overlaps the write.
    nonisolated(unsafe) private static var installed: (any KernelServices)? = nil

    /// The installed services. Traps before they are installed.
    static var services: any KernelServices {
        // Valid by the discipline on `installed`: a read after the one write.
        guard let services = unsafe installed else {
            preconditionFailure("a capability was used before the kernel installed its services")
        }

        return services
    }

    /// Installs `services`, the first time; later calls change nothing.
    package static func install(_ services: any KernelServices) {
        // Valid by the discipline on `installed`: thread context, at boot, before any capability.
        guard unsafe installed == nil else {
            return
        }

        unsafe installed = services
    }
}
