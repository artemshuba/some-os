import Screen
import someOS

/// Test peer that closes both channels with a surface in hand, before acknowledging it.
public enum InterruptedCompositor: DomainProgram {
    public static let name: StaticString = "interrupted compositor"

    public static func run(_ grant: borrowing CompositorGrant) async {
        if let surface = try? await grant.surfaces.receive() {
            await grant.console.write("closed with frame \(surface.frame) in hand")
        }
    }
}
