import StoreFormat

/// Every program of a data disk, in the order of their names: one value of the collection that has their images.
///
/// A store gives nobody a list of its entries, so this one is kept. It is committed together with the images it
/// names. Whoever reads both from one revision never sees a new entry beside an old image.
public struct ProgramManifest: Equatable, StoredValue {
    /// The collection the programs are in.
    public static var collection: StoreName { "programs" }

    /// The entry the manifest is the value of.
    public static var entry: StoreName { "manifest" }

    public static var schema: Schema { Schema(name: "programs.manifest", version: 1) }

    /// The programs, in the order of their names, no two with the same.
    public private(set) var programs: [InstalledProgram] = []

    /// The manifest of a disk without programs.
    public init() {}

    public init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError) {
        guard version == Self.schema.version else {
            throw .unsupportedVersion
        }

        // The count is the disk's word, so nothing is reserved for it: a wrong one runs out of bytes.
        for _ in 0..<(try decoder.readInteger(as: UInt32.self)) {
            let program = try InstalledProgram(from: &decoder)

            if let last = programs.last, last.name >= program.name {
                throw .damaged
            }

            programs.append(program)
        }
    }

    public func encode(into encoder: inout ObjectEncoder) {
        encoder.write(UInt32(truncatingIfNeeded: programs.count))

        for program in programs {
            program.encode(into: &encoder)
        }
    }

    /// The program called `name`; nil when there is none.
    public func program(named name: StoreName) -> InstalledProgram? {
        programs.first { $0.name == name }
    }

    /// Lists `program`, in place of the one of its name when there is one.
    public mutating func install(_ program: InstalledProgram) {
        let index = programs.firstIndex { $0.name >= program.name } ?? programs.count

        if index < programs.count, programs[index].name == program.name {
            programs[index] = program
        } else {
            programs.insert(program, at: index)
        }
    }
}
