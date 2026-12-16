// expect-error: cannot find 'KernelLink' in scope
import someOS

/// Reaches past its capabilities to the kernel's services.
func reach() {
    KernelLink.install(KernelLink.services)
}
