/// Greets the person its operand names, or asks for a name and greets that one.
@main
struct Greet {
    /// The status of a command line that makes no sense.
    private static let usageStatus: Int32 = 2

    static func main() {
        let operands = CommandLine.arguments.dropFirst()

        guard operands.count <= 1 else {
            var diagnostics = StandardError()
            print("usage: greet [name]", to: &diagnostics)
            exit(usageStatus)
        }

        if let name = operands.first {
            greet(name)
            return
        }

        print("What is your name?")

        // An input that ends before a name leaves nobody to greet, which is no failure.
        if let name = readLine() {
            greet(name)
        }
    }

    private static func greet(_ name: String) {
        print("Hello, \(name)!")
    }
}
