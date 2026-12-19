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
    case fault
    case exit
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
                    try await grant.output.send(.request(.launch(8)))
                    guard case .completion(.refused) = try await grant.input.receive() else { return }
                case .exhaustion:
                    try await grant.output.send(.request(.launch(22)))
                    guard case .completion(.failed) = try await grant.input.receive() else { return }
                case .flood:
                    try await grant.output.send(.request(.launch(15)))
                    // The fixture signals only after observing the blocked writer.
                    _ = try await grant.input.receive()
                    _ = overflow(batch.count)
                case .fault:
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

@inline(never)
private func overflow(_ count: Int) -> Int {
    Int.max + count
}
