import Foundation
import Testing

@testable import ProgramDisk

/// The tool's command line.
struct DiskCommandTests {
    @Test func commandsAreRead() throws {
        #expect(try DiskCommand(["make", "a.img", "4M"]) == .make(image: "a.img", byteCount: 4 << 20))
        #expect(try DiskCommand(["make", "a.img"]) == .make(image: "a.img", byteCount: 1 << 30))
        #expect(try DiskCommand(["list", "a.img"]) == .list(image: "a.img"))
    }

    @Test func theOptionsOfAnInstallationAreRead() throws {
        let command = try DiskCommand([
            "install", "a.img", "stamp", "s.elf", "--defect", "short-image", "--description", "Stamps", "--reads-input",
        ])

        guard case .install("a.img", "stamp", "s.elf", let options) = command else {
            Issue.record("another command was read: \(command)")
            return
        }

        #expect(options.description == "Stamps")
        #expect(options.readsInput)
        #expect(options.defect == .shortImage)

        let plain = try InstallOptions(["--description", "Stamps"])
        #expect(!plain.readsInput && plain.defect == nil)
    }

    @Test(arguments: [
        [], ["make"], ["list"], ["erase", "a.img"], ["install", "a.img", "stamp"],
        ["install", "a.img", "stamp", "s.elf"],
        ["install", "a.img", "stamp", "s.elf", "--description"],
        ["install", "a.img", "stamp", "s.elf", "--description", "Stamps", "--loud"],
        ["install", "a.img", "stamp", "s.elf", "--description", "Stamps", "--defect"],
        ["install", "a.img", "stamp", "s.elf", "--description", "Stamps", "--defect", "none"],
    ])
    func otherArgumentsAreRefused(arguments: [String]) {
        #expect(throws: ProgramDiskError.self) { try DiskCommand(arguments) }
    }

    @Test func sizesAreWholeBlocks() throws {
        #expect(try ImageSize.byteCount(in: "1048576") == 1 << 20)
        #expect(try ImageSize.byteCount(in: "8K") == 8192)
        #expect(try ImageSize.byteCount(in: "1T") == 1 << 40)

        for text in ["", "M", "0", "-4M", "+4M", "4m", "4 M", "4097", "9223372036854775807", "99999999999T"] {
            #expect(throws: ProgramDiskError.badSize(text)) { try ImageSize.byteCount(in: text) }
        }
    }

    @Test func aDiskIsMadeFilledAndListed() async throws {
        let folder = try TemporaryFolder()
        let image = folder.path("disk.img")
        let file = folder.path("stamp.elf")
        try Data(SampleProgram.bytes()).write(to: URL(filePath: file))

        _ = try await DiskCommand(["make", image, "1M"]).run()
        #expect(try await DiskCommand(["list", image]).run().hasSuffix("no programs"))

        _ = try await DiskCommand(["install", image, "stamp", file, "--description", "Stamps"]).run()
        #expect(try await DiskCommand(["list", image]).run().hasPrefix("stamp: Stamps (8192 bytes, SHA-256 "))
    }
}
