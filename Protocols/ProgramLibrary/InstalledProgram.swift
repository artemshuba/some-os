import StoreFormat

/// One program of a data disk, as the ``ProgramManifest`` lists it: what a shell shows of it, and what its
/// image must be.
///
/// It says what lies in the store, never that anybody may run it.
public struct InstalledProgram: Equatable, Sendable {
    /// The most bytes an image may have: as many as a box has page frames, since every byte that is loaded
    /// lies in one of them. A host test compares it with the kernel's budget.
    public static let maximumImageByteCount: UInt64 = 262_144

    /// What the name of an image's entry starts with, so that no program's name is that of the manifest.
    private static let imagePrefix = "image."

    /// The name it is started by.
    public let name: StoreName

    /// What it does, in a few words.
    public let description: String

    /// Whether it reads its input, so that a shell gives it the console's.
    public let readsInput: Bool

    /// How many bytes its image has.
    public let imageByteCount: UInt64

    /// The SHA-256 of its image.
    public let imageDigest: Digest

    /// The entry its image is the large value of.
    public let imageName: StoreName

    /// The program `name`, whose image has `imageByteCount` bytes and the digest `imageDigest`; nil when the name
    /// is too long for its image's entry.
    public init?(
        name: StoreName,
        description: String,
        readsInput: Bool,
        imageByteCount: UInt64,
        imageDigest: Digest
    ) {
        guard let imageName = StoreName(Self.imagePrefix + name.text) else {
            return nil
        }

        self.name = name
        self.description = description
        self.readsInput = readsInput
        self.imageByteCount = imageByteCount
        self.imageDigest = imageDigest
        self.imageName = imageName
    }

    /// The program `decoder` reads.
    ///
    /// - Throws: ``ObjectError/damaged`` when the bytes are none.
    init(from decoder: inout ObjectDecoder) throws(ObjectError) {
        let name = try decoder.readName()
        let description = try decoder.readString()
        let readsInput = try decoder.readBool()
        let imageByteCount = try decoder.readInteger(as: UInt64.self)
        let imageDigest = try decoder.readDigest()

        let program = InstalledProgram(
            name: name, description: description, readsInput: readsInput, imageByteCount: imageByteCount,
            imageDigest: imageDigest)

        guard let program else {
            throw .damaged
        }

        self = program
    }

    /// Why an image of `byteCount` bytes, nil when the store has none, is not worth reading: it is not the one
    /// listed, or no box could load it. Nil when it may be the right one, which its digest then tells.
    public func refusal(ofImageWith byteCount: UInt64?) -> ProgramRefusal? {
        // What the list says comes first, so that an image too large to load is never called a broken one.
        guard imageByteCount <= Self.maximumImageByteCount else {
            return .tooLarge
        }

        return byteCount == imageByteCount && imageByteCount > 0 ? nil : .incomplete
    }

    /// Writes the program to `encoder`.
    func encode(into encoder: inout ObjectEncoder) {
        encoder.write(name)
        encoder.write(description)
        encoder.write(readsInput)
        encoder.write(imageByteCount)
        encoder.write(imageDigest)
    }
}
