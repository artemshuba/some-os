import ShellSession
import someOS

/// The session withholds input until readiness. This peer never supplies the reply.
public enum SilentShell: DomainProgram {
    public static let name: StaticString = "silent shell"

    public static func run(_ grant: borrowing ShellGrant) async {
        _ = try? await grant.input.receive()
    }
}
