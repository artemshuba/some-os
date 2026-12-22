import Testing

@testable import ProgramLibrary
@testable import StoreFormat

/// The list of a disk's programs: how it is kept in order, and that bytes which are no such list are refused.
struct ProgramManifestTests {
    private static let digest = SHA256.digest(of: [1, 2, 3].span)

    @Test func aManifestIsWhatWasEncoded() throws {
        var manifest = ProgramManifest()
        manifest.install(try Self.program("stamp"))
        manifest.install(try Self.program("answer", readsInput: true, byteCount: .max))

        #expect(try ObjectContents(encoding: manifest).decoded(as: ProgramManifest.self) == manifest)
        #expect(try ObjectContents(encoding: ProgramManifest()).decoded(as: ProgramManifest.self).programs.isEmpty)
    }

    @Test func programsAreInTheOrderOfTheirNames() throws {
        var manifest = ProgramManifest()

        for name in ["stamp", "answer", "zero", "bell"] {
            manifest.install(try Self.program(name))
        }

        #expect(manifest.programs.map(\.name.text) == ["answer", "bell", "stamp", "zero"])
    }

    @Test func aProgramTakesThePlaceOfTheOneOfItsName() throws {
        var manifest = ProgramManifest()
        manifest.install(try Self.program("answer"))
        manifest.install(try Self.program("stamp"))
        manifest.install(try Self.program("answer", byteCount: 9))

        #expect(manifest.programs.count == 2)
        #expect(manifest.program(named: "answer")?.imageByteCount == 9)
        #expect(manifest.program(named: "bell") == nil)
    }

    @Test func namesLeaveRoomForTheirImagesEntry() throws {
        #expect(try Self.program("manifest").imageName != ProgramManifest.entry)
        #expect(try Self.program(String(repeating: "a", count: 25)).imageName.text.utf8.count == 31)

        let tooLong = try #require(StoreName(String(repeating: "a", count: 26)))
        #expect(
            InstalledProgram(
                name: tooLong, description: "Stamps", readsInput: false, imageByteCount: 3, imageDigest: Self.digest)
                == nil)
    }

    @Test func aManifestHasRoomForFiveHundredPrograms() throws {
        let description = String(repeating: "d", count: 48)
        var manifest = ProgramManifest()

        for number in 0..<500 {
            let name = try #require(StoreName("program\(number)"))
            let program = InstalledProgram(
                name: name, description: description, readsInput: false, imageByteCount: 3, imageDigest: Self.digest)
            manifest.install(try #require(program))
        }

        #expect(try ObjectContents(encoding: manifest).decoded(as: ProgramManifest.self) == manifest)
    }

    @Test(arguments: [["stamp", "answer"], ["stamp", "stamp"]])
    func namesOutOfOrderOrTwiceAreDamage(names: [String]) throws {
        #expect(throws: ObjectError.damaged) { try Self.decode(names.map { try Self.program($0) }) }
    }

    @Test func aCountOfMoreProgramsThanThereAreIsDamage() throws {
        #expect(throws: ObjectError.damaged) { try Self.decode([try Self.program("stamp")], count: 2) }
        #expect(throws: ObjectError.damaged) { try Self.decode([], count: .max) }
    }

    @Test func aProgramAfterTheLastIsDamage() throws {
        #expect(throws: ObjectError.damaged) { try Self.decode([try Self.program("stamp")], count: 0) }
    }

    @Test func aLaterVersionIsNotRead() throws {
        let schema = Schema(name: ProgramManifest.schema.name, version: ProgramManifest.schema.version + 1)
        let contents = try ObjectContents(schema: schema, links: [], payload: [0, 0, 0, 0])

        #expect(throws: ObjectError.unsupportedVersion) { try contents.decoded(as: ProgramManifest.self) }
    }

    // MARK: - Fixtures

    /// A program called `name`; an error when it can have no such name.
    private static func program(
        _ name: String,
        readsInput: Bool = false,
        byteCount: UInt64 = 3
    ) throws -> InstalledProgram {
        let storeName = try #require(StoreName(name))

        return try #require(
            InstalledProgram(
                name: storeName, description: "Does \(name)", readsInput: readsInput, imageByteCount: byteCount,
                imageDigest: digest))
    }

    /// The manifest of an object that says it has `count` programs, by default as many as there are, and has
    /// `programs` as they are given.
    private static func decode(_ programs: [InstalledProgram], count: UInt32? = nil) throws -> ProgramManifest {
        var encoder = ObjectEncoder()
        encoder.write(count ?? UInt32(programs.count))

        for program in programs {
            program.encode(into: &encoder)
        }

        return try ObjectContents(schema: ProgramManifest.schema, links: [], payload: encoder.payload).decoded()
    }
}
