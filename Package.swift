// swift-tools-version: 6.2

import PackageDescription

/// The host build of the kernel's pure logic, for unit tests on macOS.
///
/// The kernel itself is built by the Makefile for bare metal and is not a product of this package.
/// `Support` is compiled here from the same sources, with strict memory safety as an error, as in
/// the kernel build. macOS 15 is the first to have the `Synchronization` module the kernel's
/// atomics come from.
let package = Package(
    name: "SwiftOS",
    platforms: [.macOS(.v15)],
    targets: [
        .target(
            name: "Support",
            path: "Kernel/Support",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "SupportTests",
            dependencies: ["Support"],
            path: "Tests/SupportTests",
            resources: [.copy("DeviceTree/Fixtures")]
        ),
    ]
)
