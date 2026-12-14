import SwiftOS

/// A typed domain that answers: it takes the console ping hands it, says it is ready in a line
/// longer than a console's buffer, answers each request with the number's double on the sender the
/// request carried, and when ping is gone says how many it answered, on the console it was handed.
///
/// Its ready line fills the console's buffer while ping, which waits for its answers, still holds
/// its own console open: the kernel must read both consoles at once.
public enum Pong: DomainProgram {
    public static let name: StaticString = "pong"

    /// How many times the ready line repeats its word: 60 × 5 bytes, past a console's 256.
    private static let readyWordCount = 60

    public static func run(_ grant: borrowing PongGrant) async {
        let console: Console

        do throws(ChannelError) {
            console = try await grant.consoles.receive()
        } catch {
            return
        }

        await console.write("ready for requests: " + String(repeating: "pong ", count: readyWordCount))
        var answered = 0

        while true {
            do throws(ChannelError) {
                let request = try await grant.requests.receive()
                let number = request.first
                let answerSender = request.second
                try await answerSender.send(number * 2)
                answered += 1
            } catch {
                break
            }
        }

        await console.write("answered \(answered) requests on the console ping handed it")
    }
}
