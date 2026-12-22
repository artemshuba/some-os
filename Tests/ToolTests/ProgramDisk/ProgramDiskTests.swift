import Foundation
import ProgramLibrary
import StoreFormat
import Testing

@testable import ProgramDisk

/// Disks with programs, as files: what is installed is what a store read anew has.
struct ProgramDiskTests {
    /// A disk that a handful of large programs fill: a store keeps most of the smallest for itself, 1 MiB.
    private static let tightByteCount = 2 << 20

    /// One with room for whatever else a test installs.
    private static let byteCount = 4 << 20

    private let folder: TemporaryFolder

    /// Where the test's disk is.
    private let path: String

    init() throws {
        folder = try TemporaryFolder()
        path = folder.path("disk.img")
    }

    @Test func anInstalledProgramIsOnTheDisk() async throws {
        // More than one piece of a large value.
        let file = SampleProgram.bytes(pageCount: 40)
        try await makeDisk()
        #expect(try await DiskContents(ofImageAt: path).programs.isEmpty)

        try await install(file, as: "stamp", readsInput: true)
        let contents = try await DiskContents(ofImageAt: path)

        #expect(contents.programs.map(\.name) == ["stamp"])
        #expect(contents.programs.first?.imageDigest == SHA256.digest(of: file.span))
        #expect(contents.programs.first?.readsInput == true)
        #expect(contents.images == ["stamp": file])
    }

    @Test func aProgramReplacesTheOneOfItsNameAlone() async throws {
        let old = SampleProgram.bytes(filler: 1)
        let new = SampleProgram.bytes(pageCount: 2, filler: 2)
        try await makeDisk()
        try await install(old, as: "stamp")
        try await install(old, as: "answer")
        try await install(new, as: "stamp")

        let contents = try await DiskContents(ofImageAt: path)
        #expect(contents.programs.map(\.name) == ["answer", "stamp"])
        #expect(contents.images == ["answer": old, "stamp": new])
    }

    /// Together they take several times the disk, so what was replaced has to become free.
    @Test func programsAreReplacedForAsLongAsOneFits() async throws {
        try await makeDisk(byteCount: Self.tightByteCount)

        for filler in 1...12 as ClosedRange<UInt8> {
            let file = SampleProgram.bytes(pageCount: 40, filler: filler)
            try await install(file, as: "stamp")
            #expect(try await DiskContents(ofImageAt: path).images == ["stamp": file])
        }
    }

    @Test func aFullDiskKeepsWhatItHas() async throws {
        try await makeDisk(byteCount: Self.tightByteCount)
        var installed: [String: [UInt8]] = [:]
        var failure: ProgramDiskError?

        for number in 1...12 as ClosedRange<UInt8> where failure == nil {
            let file = SampleProgram.bytes(pageCount: 40, filler: number)

            do {
                try await install(file, as: "p\(number)")
                installed["p\(number)"] = file
            } catch {
                failure = error
            }
        }

        guard case .store(.full) = failure else {
            Issue.record("the disk took everything, or failed otherwise: \(String(describing: failure))")
            return
        }

        #expect(!installed.isEmpty)
        #expect(try await DiskContents(ofImageAt: path).images == installed)
    }

    @Test func aDiskOfOneTebibyteTakesLittleRoom() async throws {
        try await makeDisk(byteCount: 1 << 40)
        try await install(SampleProgram.bytes(), as: "stamp")

        var status = stat()
        try #require(unsafe stat(path, &status) == 0)
        #expect(status.st_size == 1 << 40)
        #expect(status.st_blocks * 512 < 16 << 20)
        #expect(try await DiskContents(ofImageAt: path).images == ["stamp": SampleProgram.bytes()])
    }

    @Test func aDiskSmallerThanAnyStoreIsNotMade() async throws {
        await #expect(throws: ProgramDiskError.store(.tooSmall)) {
            _ = try await ProgramDisk(makingImageAt: path, byteCount: 1 << 19)
        }

        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func anImageWithoutAStoreIsLeftAsItIs() async throws {
        let data = Data(repeating: 0, count: Self.byteCount)
        try data.write(to: URL(filePath: path))

        await #expect(throws: ProgramDiskError.store(.notProvisioned)) {
            _ = try await ProgramDisk(openingImageAt: path)
        }

        #expect(try Data(contentsOf: URL(filePath: path)) == data)
    }

    // MARK: - Defects

    /// Each defect is what the system checks for, and nothing else is wrong.
    @Test(arguments: Defect.allCases)
    func aDefectIsTheOneThatWasAskedFor(defect: Defect) async throws {
        let sound = try Installation(SampleProgram.bytes(), as: "stamp", description: "Stamps", readsInput: false)
        try await makeDisk()

        do {
            var disk = try await ProgramDisk(openingImageAt: path)
            try await disk.install(try sound.with(defect))
        }

        let contents = try await DiskContents(ofImageAt: path)
        let program = try #require(contents.programs.first)
        let image = contents.images["stamp"]
        let hasItsSize = image.map { UInt64($0.count) == program.imageByteCount }
        let hasItsDigest = image.map { SHA256.digest(of: $0.span) == program.imageDigest }

        switch defect {
        case .missingImage:
            #expect(image == nil)

        case .shortImage:
            #expect(hasItsSize == false)

        case .wrongDigest:
            #expect(hasItsSize == true && hasItsDigest == false)

        case .damagedProgram:
            #expect(hasItsSize == true && hasItsDigest == true)
            #expect(image?.first != 0x7f)

        case .oversizedImage:
            #expect(hasItsSize == true && hasItsDigest == true)
            #expect(program.imageByteCount == InstalledProgram.maximumImageByteCount + 1)
        }
    }

    // MARK: - Steps

    private func makeDisk(byteCount: Int = Self.byteCount) async throws(ProgramDiskError) {
        _ = try await ProgramDisk(makingImageAt: path, byteCount: byteCount)
    }

    private func install(
        _ file: [UInt8],
        as name: String,
        readsInput: Bool = false
    ) async throws(ProgramDiskError) {
        var disk = try await ProgramDisk(openingImageAt: path)
        try await disk.install(try Installation(file, as: name, description: "Does \(name)", readsInput: readsInput))
    }
}
