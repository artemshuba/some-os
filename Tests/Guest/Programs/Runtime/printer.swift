/// Prints a value of every kind that needs no heap, and never ends the line: nothing is written before
/// the program returns, so all of it is the tail the runtime must deliver.
///
/// `ApplicationsDemonstration` expects these bytes. Change both together.
@main
struct Printer {
    static func main() {
        print("text", terminator: " ")
        print(42, terminator: " ")
        print(-7, terminator: " ")
        print(true, terminator: " ")
        Swift.print("tail;", terminator: "")
    }
}
