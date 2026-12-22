import Foundation

/// Makes images of data disks and installs programs in them, on the build host: a disk with its programs is what
/// the system finds beside its boot disk.
@main
struct ProgramDiskTool {
    static func main() async {
        do {
            print(try await DiskCommand(Array(CommandLine.arguments.dropFirst())).run())
        } catch {
            FileHandle.standardError.write(Data("error: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }
}
