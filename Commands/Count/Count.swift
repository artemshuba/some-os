/// Prints how many lines its input has. The last one counts without its line feed too.
@main
struct Count {
    /// The status of a command line that makes no sense.
    private static let usageStatus: Int32 = 2

    /// The status after a line that could not be read. A number would then be wrong, so none is printed.
    private static let failureStatus: Int32 = 1

    static func main() {
        guard CommandLine.arguments.count <= 1 else {
            var diagnostics = StandardError()
            print("usage: count", to: &diagnostics)
            exit(usageStatus)
        }

        var lineCount = 0

        do throws(InputError) {
            while try StandardInput.readLine() != nil {
                lineCount += 1
            }
        } catch {
            exit(failureStatus)
        }

        print(lineCount)
    }
}
