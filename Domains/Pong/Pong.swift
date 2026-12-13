import SwiftOS

/// A typed domain that answers: it takes the console ping hands it, answers each request with the
/// number's double on the sender the request carried, and when ping is gone says how many it
/// answered, on the console it was handed.
public enum Pong: DomainProgram {
    public static let name: StaticString = "pong"

    public static func run(_ grant: borrowing PongGrant) async {
        let console: Console

        do throws(ChannelError) {
            console = try await grant.consoles.receive()
        } catch {
            return
        }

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
