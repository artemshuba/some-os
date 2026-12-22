import Arch
import Support

/// The executable file a box runs, wherever its bytes are.
///
/// Loading copies what the box needs into the box's own frames, so the image is needed only until then.
/// The checks of the file are the same for every case (``ELFImage``).
///
/// - Context: Thread.
enum ProgramImage: ~Copyable {
    /// A program of the kernel's own constants, if this kernel carries it.
    case bundled(BundledProgram)

    /// A file brought into pages for one launch.
    case staged(StagedImage)

    /// The file's bytes, to read while the image lives; nil for a program this kernel does not carry.
    var bytes: MappedBytes? {
        switch self {
        case .bundled(let program): program.bytes
        case .staged(let image): image.bytes
        }
    }
}
