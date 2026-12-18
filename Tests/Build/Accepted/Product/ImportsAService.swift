import Terminal

/// The product importing a service, as the EFI kernels' Core does: it must build against the modules
/// those kernels see, so that Rejected/Product/ImportsAGuestDomain.swift fails for its guest domain alone.
///
/// `make test-fixture` compiles it as the EFI kernels' Core would see its modules. It is never part of
/// the kernel.
func terminalName() -> StaticString {
    Terminal.name
}
