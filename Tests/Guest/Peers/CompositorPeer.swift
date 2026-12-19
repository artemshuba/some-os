import Screen
import someOS

/// Keep the only surface while waiting for a second one. The stream stays open.
public enum StalledCompositor: DomainProgram {
    public static let name: StaticString = "stalled compositor"

    public static func run(_ grant: borrowing CompositorGrant) async {
        guard let surface = try? await grant.surfaces.receive() else { return }
        guard let _ = try? await grant.surfaces.receive() else { return }
        try? await grant.shown.send(surface)
    }
}
