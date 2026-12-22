/// What is wrong on purpose with an installed program, so that a test can have the system refuse it.
enum Defect: String, CaseIterable {
    /// The manifest lists the program, and there is no image.
    case missingImage = "missing-image"

    /// The image lacks its last byte.
    case shortImage = "short-image"

    /// One byte of the image is another than when its digest was taken.
    case wrongDigest = "wrong-digest"

    /// The image is what the manifest says, and no executable.
    case damagedProgram = "damaged-program"

    /// The image is what the manifest says, and has one byte more than any may have.
    case oversizedImage = "oversized-image"
}
