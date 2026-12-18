// expect-error: no such module 'Greeter'
import Greeter
import Terminal

/// The product reaching for a guest test's domain. The EFI kernels build no guest domain, and their Core
/// searches only the drivers' and services' module folders, so this import must fail even though the
/// guest domains' modules are built in the same build directory for the direct kernel.
///
/// `make test-fixture` compiles it as the EFI kernels' Core would see its modules and expects the error
/// on its first line. Without the first import it compiles, as Accepted/Product/ImportsAService.swift
/// does. It is never part of the kernel.
func greeterName() -> StaticString {
    Greeter.name
}
