/// Changes copies of an array and of a string and prints both sides: a copy shares its storage until
/// it is written to. The strings are longer than the runtime's buffer and not ASCII, so a character's
/// bytes fall on both sides of a request.
///
/// `ApplicationsDemonstration` expects these bytes. Change both together.
@main
struct Copies {
    /// How many times the greeting is repeated: 80 times 21 bytes, more than the buffer's 1024.
    private static let greetingCount = 80

    static func main() {
        let numbers = Array(1...100)
        var changed = numbers
        changed[0] = 1001
        print("\(numbers.reduce(0, +)) \(changed.reduce(0, +))")

        var text = ""

        for _ in 0..<greetingCount {
            text += "Привет, Swift! "
        }

        let kept = text
        text += "Ещё!"
        print(kept)
        print(text)
    }
}
