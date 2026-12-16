// swift-tools-version: 6.2

import PackageDescription

/// Host tests compile the same independent ELF reader as the EFI image.
let package = Package(
    name: "Loader",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "LoaderSupport", path: "Support",
            swiftSettings: [
                .strictMemorySafety(), .treatWarning("StrictMemorySafety", as: .error),
            ]),
        .testTarget(name: "LoaderTests", dependencies: ["LoaderSupport"], path: "Tests"),
    ]
)
