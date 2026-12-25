import ShellSession
import ShellSyntax
import someOS

/// The session withholds input until readiness. This peer never supplies the reply.
public enum SilentShell: DomainProgram {
    public static let name: StaticString = "silent shell"

    public static func run(_ grant: borrowing ShellGrant) async {
        _ = try? await grant.input.receive()
    }
}

/// Only the isolated session image assigns meanings to these leading control bytes.
public enum ShellProbe: UInt8 {
    case unlisted = 1
    case exhaustion
    case flood
    case pasteFault
    case exit
    case malformed
    case pair
    case ask
    case starve

    /// Past the line feed, 10, which is what an empty line sends.
    case fill = 11
    case starveGroup

    /// Only the guest fixture submits this batch. It waits for the sender to end before reading.
    case faultWithShutdown = 14
}

/// Keep the real editor and command loop for all ordinary batches.
public enum ExercisedShell: DomainProgram {
    public static let name: StaticString = "exercised shell"

    public static func run(_ grant: borrowing ShellGrant) async {
        var line = ConsoleLine()
        do throws(ChannelError) {
            try await grant.output.send(.ready)
            try await grant.output.send(.prompt)
            try await grant.output.send(.batchComplete)
            while case .bytes(let batch) = try await grant.input.receive() {
                guard batch.count > 0, let probe = ShellProbe(rawValue: batch[0]) else {
                    guard try await Shell.process(batch, line: &line, grant: grant) else { return }
                    continue
                }
                switch probe {
                case .unlisted:
                    try await grant.output.send(.request(.launch(request("hello"))))
                    guard case .stageRefusal(.unknown, stage: 0) = try await grant.input.receive() else { return }

                    // Every command of a request is checked, not only the first: none of these may start one.
                    for (stages, refusal) in joinedRequests() {
                        try await grant.output.send(.request(.launch(ShellLaunch(uncheckedStages: stages))))
                        guard case .stageRefusal(let result, stage: 1) = try await grant.input.receive(),
                            result == refusal
                        else { return }
                    }
                case .malformed:
                    // Each value claims something its bytes do not say. None may start a program.
                    for forged in malformedRequests() {
                        try await grant.output.send(.request(.launch(forged)))
                        guard case .completion(.invalid) = try await grant.input.receive() else { return }
                    }
                case .exhaustion:
                    try await grant.output.send(.request(.launch(request("exhaustion"))))
                    guard case .completion(.faulted) = try await grant.input.receive() else { return }
                case .flood, .ask:
                    // The program that asks hands its question on to another, which waits for the next line.
                    let asking = ShellLaunch(uncheckedStages: [[Array("greet".utf8)], [Array("count".utf8)]])
                    try await grant.output.send(.request(.launch(probe == .flood ? request("flooder") : asking)))
                    // The fixture signals only after observing the blocked program.
                    _ = try await grant.input.receive()
                    _ = overflow(batch.count)
                case .starve:
                    try await grant.output.send(.request(.launch(request("version"))))
                    guard case .completion(.noThread) = try await grant.input.receive() else { return }
                case .starveGroup:
                    // Whether the stage that got a thread was stopped for the other or none got one, the
                    // launch had no thread: the stop is no cancellation.
                    let group = ShellLaunch(uncheckedStages: [[Array("version".utf8)], [Array("count".utf8)]])
                    try await grant.output.send(.request(.launch(group)))
                    guard case .completion(.noThread) = try await grant.input.receive() else { return }
                case .pair:
                    // Both requests wait in the outbox before either is answered.
                    try await grant.output.send(.request(.launch(request("version"))))
                    try await grant.output.send(.request(.launch(request("version"))))
                    guard case .completion(.exited(status: 0)) = try await grant.input.receive(),
                        case .completion(.refused) = try await grant.input.receive()
                    else { return }
                case .fill:
                    let words = [Array("reader".utf8), Array("fill".utf8)]
                    try await grant.output.send(.request(.launch(ShellLaunch(unchecked: words))))
                    guard case .completion = try await grant.input.receive() else { return }
                case .pasteFault:
                    // The host is serving requests here. A shutdown sent before the fault could take effect.
                    _ = overflow(batch.count)
                case .faultWithShutdown:
                    try await grant.output.send(.request(.powerOff))
                    _ = overflow(batch.count)
                case .exit:
                    return
                }
                try await grant.output.send(.prompt)
                try await grant.output.send(.batchComplete)
            }
        } catch {
            return
        }
    }
}

/// Fail during the very first turn, before the owner can admit a command.
public enum FaultBeforeReady: DomainProgram {
    public static let name: StaticString = "early fault"

    public static func run(_ grant: borrowing ShellGrant) async {
        _ = overflow(1)
    }
}

/// A well-formed request for `name` without operands.
private func request(_ name: String) -> ShellLaunch {
    ShellLaunch(unchecked: [Array(name.utf8)])
}

/// Requests whose second command the session must refuse, each with its refusal, after a first one it
/// grants: a command the session may not launch, a program that reads nothing, and a name it does not list.
private func joinedRequests() -> [([[[UInt8]]], ShellResult)] {
    let version = [Array("version".utf8)]
    return [
        ([version, [Array("count".utf8)]], .refused),
        ([version, version], .takesNoInput),
        ([version, [Array("hello".utf8)]], .unknown),
    ]
}

/// Requests whose counts, names or bytes the session must refuse, all around a name it grants.
private func malformedRequests() -> [ShellLaunch] {
    let version = Array("version".utf8)
    return [
        ShellLaunch(unchecked: [version], wordCount: 2),
        ShellLaunch(unchecked: [version], byteCount: version.count),
        ShellLaunch(unchecked: [version], byteCount: -1),
        ShellLaunch(unchecked: [version], byteCount: 97),
        ShellLaunch(unchecked: [version + [7]]),
        ShellLaunch(unchecked: [[], version]),
        ShellLaunch(unchecked: [version] + Array(repeating: [], count: 9)),
        ShellLaunch(unchecked: []),
        ShellLaunch(uncheckedStages: [[version], [version]], wordCounts: [1, 2]),
        ShellLaunch(uncheckedStages: [[version], [version]], wordCounts: [0, 2]),
        ShellLaunch(uncheckedStages: [[version], [], [version]]),
        ShellLaunch(uncheckedStages: Array(repeating: [version], count: 5)),
    ]
}

@inline(never)
private func overflow(_ count: Int) -> Int {
    Int.max + count
}
