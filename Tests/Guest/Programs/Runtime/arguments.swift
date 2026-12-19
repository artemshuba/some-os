/// Prints how many words it was started with and each of them between brackets, then whether asking
/// again gives the same.
///
/// `ArgumentsDemonstration` expects these bytes. Change both together.
@main
struct Arguments {
    static func main() {
        let arguments = CommandLine.arguments
        print("words: \(arguments.count)")

        for argument in arguments {
            print("[\(argument)]")
        }

        // Comparing strings needs Unicode tables, which a program does not have; their bytes do not.
        let again = CommandLine.arguments
        let haveSameBytes = zip(again, arguments).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
        let isSame = again.count == arguments.count && haveSameBytes
        print(isSame ? "again: the same" : "again: others")
    }
}
