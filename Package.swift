// swift-tools-version: 6.2

import PackageDescription

/// The host build of the kernel's pure logic and of the libraries, for unit tests on macOS.
///
/// The kernel itself is built by the Makefile for bare metal and is not a product of this package.
/// `Support` and the libraries are compiled here from the same sources, with strict memory safety as an error, as in
/// the kernel build. macOS 26 is the first whose standard library has `InlineArray`, which the
/// thread-stack region's bitmap is; the `Synchronization` module the kernel's atomics come from is
/// older.
let package = Package(
    name: "SwiftOS",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "Support",
            path: "Kernel/Support",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .target(
            name: "StoreFormat",
            path: "Libraries/StoreFormat",
            swiftSettings: [
                // Its tests hash gigabytes, in Swift of its own. Optimized file by file, its generic code stays
                // generic, and they take eight times the processor's time. The index wants several outputs of a
                // module compiled as a whole, which several threads give.
                .unsafeFlags(["-O", "-whole-module-optimization", "-num-threads", "4"]),
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "StoreFormatTests",
            dependencies: ["StoreFormat"],
            path: "Tests/LibraryTests/StoreFormat",
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
        .testTarget(
            name: "SupportTests",
            dependencies: ["Support"],
            path: "Tests/SupportTests",
            resources: [.copy("DeviceTree/Fixtures")]
        ),
    ]
)
