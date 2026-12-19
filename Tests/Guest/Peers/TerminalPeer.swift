import someOS

/// Wait for input that the owner cannot send before readiness.
public enum SilentTerminal: DomainProgram {
    public static let name: StaticString = "silent terminal"

    public static func run(_ grant: borrowing TerminalGrant) async {
        _ = try? await grant.input.receive()
    }
}
