// swift-tools-version: 6.2

import PackageDescription

/// The host build of the kernel's pure logic and of the libraries, for unit tests on macOS.
///
/// The kernel itself is built by the Makefile for bare metal and is not a product of this package.
/// `Support` and the libraries are compiled here from the same sources, with strict memory safety as an error, as in
/// the kernel build. macOS 26 is the first whose standard library has `InlineArray`, which the
/// thread-stack region's bitmap is; the `Synchronization` module the kernel's atomics come from is
/// older.
///
/// The Makefile runs the tests in the release configuration: they hash gigabytes, in Swift of the library's own, and
/// take eight times the processor's time when its generic code stays generic. Flags of a target do not do instead: the
/// build system waits for the files that its configuration writes, and a clean build fails.
let package = Package(
    name: "someOS",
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
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .target(
            name: "StoreTrace",
            path: "Libraries/StoreTrace",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .target(
            name: "SomeGraphics",
            path: "Libraries/SomeGraphics",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .executableTarget(
            name: "LayerViewer",
            dependencies: ["SomeGraphics"],
            path: "Tools/LayerViewer"
        ),
        .testTarget(
            name: "SomeGraphicsTests",
            dependencies: ["SomeGraphics"],
            path: "Tests/LibraryTests/SomeGraphics"
        ),
        .target(
            name: "RasterText",
            path: "Libraries/RasterText",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "RasterTextTests",
            dependencies: ["RasterText"],
            path: "Tests/LibraryTests/RasterText"
        ),
        .target(
            name: "IPv4",
            path: "Libraries/IPv4",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "IPv4Tests",
            dependencies: ["IPv4", "Ethernet", "TCP"],
            path: "Tests/LibraryTests/IPv4"
        ),
        .target(
            name: "TCP",
            path: "Libraries/TCP",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "TCPTests",
            dependencies: ["TCP"],
            path: "Tests/LibraryTests/TCP"
        ),
        .target(
            name: "Ethernet",
            path: "Libraries/Ethernet",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "EthernetTests",
            dependencies: ["Ethernet"],
            path: "Tests/LibraryTests/Ethernet"
        ),
        .target(
            name: "HTTP",
            path: "Libraries/HTTP",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "HTTPTests",
            dependencies: ["HTTP"],
            path: "Tests/LibraryTests/HTTP"
        ),
        .target(
            name: "SiteFormat",
            dependencies: ["StoreFormat"],
            path: "Protocols/SiteFormat",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "SiteFormatTests",
            dependencies: ["SiteFormat", "StoreFormat"],
            path: "Tests/LibraryTests/SiteFormat",
            resources: [.copy("Fixtures")]
        ),
        .target(
            name: "ShellSyntax",
            path: "Libraries/ShellSyntax",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "ShellSyntaxTests",
            dependencies: ["ShellSyntax"],
            path: "Tests/LibraryTests/ShellSyntax"
        ),
        .target(
            name: "ShellSession",
            dependencies: ["ShellSyntax"],
            path: "Protocols/ShellSession",
            exclude: ["Transfer.swift"],
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "ShellSessionTests",
            dependencies: ["ShellSession", "ShellSyntax"],
            path: "Tests/LibraryTests/ShellSession"
        ),
        .target(
            name: "ProgramLibrary",
            dependencies: ["StoreFormat"],
            path: "Protocols/ProgramLibrary",
            exclude: ["ProgramReply.swift", "ProgramRequest.swift"],
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "ProgramLibraryTests",
            dependencies: ["ProgramLibrary", "StoreFormat"],
            path: "Tests/LibraryTests/ProgramLibrary"
        ),
        .executableTarget(
            name: "ProgramDisk",
            dependencies: ["ProgramLibrary", "ShellSession", "ShellSyntax", "StoreFormat", "Support"],
            path: "Tools/ProgramDisk",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "ProgramDiskTests",
            dependencies: ["ProgramDisk", "ProgramLibrary", "ShellSyntax", "StoreFormat", "Support"],
            path: "Tests/ToolTests/ProgramDisk"
        ),
        .target(
            name: "KeyboardLayout",
            path: "Libraries/KeyboardLayout",
            swiftSettings: [
                .strictMemorySafety(),
                .treatWarning("StrictMemorySafety", as: .error),
            ]
        ),
        .testTarget(
            name: "KeyboardLayoutTests",
            dependencies: ["KeyboardLayout"],
            path: "Tests/LibraryTests/KeyboardLayout"
        ),
        .testTarget(
            name: "StoreFormatTests",
            dependencies: ["SiteFormat", "StoreFormat", "StoreTrace"],
            path: "Tests/LibraryTests/StoreFormat"
        ),
        .testTarget(
            name: "SupportTests",
            dependencies: ["Support"],
            path: "Tests/SupportTests",
            resources: [.copy("DeviceTree/Fixtures")]
        ),
    ]
)
