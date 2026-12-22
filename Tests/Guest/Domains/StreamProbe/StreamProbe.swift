import Transport
import someOS

/// A server of the network service that does to each stream what the stream's first four bytes ask
/// (``ProbeCommand``): it runs out of time on reads and writes, waits for the service to go, and faults.
/// It says what it saw in notes.
///
/// It serves one listener after another, one for each life of the network service, until no more come.
public enum StreamProbe: DomainProgram {
    public static let name: StaticString = "stream probe"

    public static func run(_ grant: borrowing StreamProbeGrant) async {
        guard let clock = try? await grant.clocks.receive(),
            let tools = try? ProbeTools(allowance: grant.allowance, clock: clock, notes: grant.notes)
        else {
            return
        }

        await tools.note(await InterruptedFinish.canResume() ? .finishResumed : .unexpected)

        while var listener = try? await grant.listeners.receive() {
            await serve(&listener, tools: tools)
        }
    }

    /// Accepts the connections of `listener` until its service is gone, and serves each in a task of its
    /// own. Returns once all of them are over.
    private static func serve(_ listener: inout StreamListener, tools: ProbeTools) async {
        await withDiscardingTaskGroup { group in
            while true {
                do throws(StreamError) {
                    let session = ProbeSession(try await listener.accept(), tools: tools)
                    group.addTask { await session.run() }
                } catch {
                    await tools.note(.acceptEnded)
                    return
                }
            }
        }
    }
}
