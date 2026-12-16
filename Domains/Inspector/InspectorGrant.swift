import Store
import SwiftOS

/// What the inspector is started with: its console, and its right to have the store read and checked. It has no
/// right to a collection, and needs no pages: no value ever reaches it.
public struct InspectorGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where its right comes from, one for each life of the storage domain.
    public let rights: Receiver<Sender<InspectionRequest>>

    public init(console: consuming Console, rights: consuming Receiver<Sender<InspectionRequest>>) {
        self.console = console
        self.rights = rights
    }
}
