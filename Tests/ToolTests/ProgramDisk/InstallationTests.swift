import ProgramLibrary
import StoreFormat
import Support
import Testing

@testable import ProgramDisk

/// What the tool refuses to install, so that no disk gets a program the system could not start.
struct InstallationTests {
    @Test func theLimitOfAnImageIsWhatABoxHasPageFramesFor() {
        let byteCount = UInt64(BoxFrameBudget.pageCountPerBox) * PageGeometry.pageByteCount
        #expect(InstalledProgram.maximumImageByteCount == byteCount)
    }

    @Test func aSoundProgramIsDescribedByItsBytes() throws {
        let file = SampleProgram.bytes()
        let program = try Installation(file, as: "stamp", description: "Stamps", readsInput: true).program

        #expect(program.name == "stamp")
        #expect(program.description == "Stamps")
        #expect(program.readsInput)
        #expect(program.imageByteCount == UInt64(file.count))
        #expect(program.imageDigest == SHA256.digest(of: file.span))
    }

    @Test(arguments: ["", "two words", "help", "a|b", "a\"b", "\u{e9}t\u{e9}", String(repeating: "a", count: 26)])
    func namesNoShellCouldStartAreRefused(name: String) {
        #expect(throws: ProgramDiskError.badName(name)) {
            try Installation(SampleProgram.bytes(), as: name, description: "Stamps", readsInput: false)
        }
    }

    @Test(arguments: ["", "two\nlines", String(repeating: "a", count: 49)])
    func descriptionsNoShellCouldShowAreRefused(description: String) {
        #expect(throws: ProgramDiskError.badDescription(description)) {
            try Installation(SampleProgram.bytes(), as: "stamp", description: description, readsInput: false)
        }
    }

    @Test func aFileThatIsNoProgramIsRefused() {
        var file = SampleProgram.bytes()
        file[0] = 0

        #expect(throws: ProgramDiskError.notAProgram(.notELF)) { try Self.install(file) }
        #expect(throws: ProgramDiskError.notAProgram(.notELF)) { try Self.install([]) }

        // The program header is cut short.
        let start = Array(SampleProgram.bytes().prefix(70))
        #expect(throws: ProgramDiskError.notAProgram(.truncated)) { try Self.install(start) }
    }

    @Test func aFileOverTheLimitIsRefused() throws {
        let limit = Int(InstalledProgram.maximumImageByteCount)
        let program = SampleProgram.bytes()
        let largest = program + [UInt8](repeating: 0, count: limit - program.count)

        _ = try Self.install(largest)
        #expect(throws: ProgramDiskError.tooLarge(byteCount: limit + 1)) { try Self.install(largest + [0]) }
    }

    /// A box has 64 page frames. Its stack takes 16, and its tables 6: the root and the one below it, and two more on
    /// the way to the program and to the stack each.
    @Test func aProgramThatLeavesNoRoomForItsStackIsRefused() throws {
        _ = try Self.install(SampleProgram.bytes(pageCount: 42))
        #expect(throws: ProgramDiskError.tooLargeForABox) { try Self.install(SampleProgram.bytes(pageCount: 43)) }
    }

    private static func install(_ file: [UInt8]) throws(ProgramDiskError) -> Installation {
        try Installation(file, as: "stamp", description: "Stamps", readsInput: false)
    }
}
