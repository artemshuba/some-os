/// Prints which build of it runs and the words it was given.
///
/// No kernel carries it: it is installed on a data disk. Two disks with two builds of it tell whether what ran
/// came from the disk.
@main
struct Stamp {
    static func main() {
        // The build writes `BuildStamp` (mk/installed.mk).
        var line = "stamp \(BuildStamp.number):"

        for word in CommandLine.arguments.dropFirst() {
            line += " \(word)"
        }

        print(line)
    }
}
