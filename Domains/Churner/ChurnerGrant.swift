import Store
import SwiftOS

/// What the churner is started with: its console, its rights to two collections, and its allowance of pages.
public struct ChurnerGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where its right to write the collection that keeps its history comes from, one for each life of the
    /// storage domain.
    public let ledgers: Receiver<Sender<StoreRequest>>

    /// Where its right to write the collection that keeps none comes from, as above.
    public let scratches: Receiver<Sender<StoreRequest>>

    /// The pages it may take: what it reads into and writes from.
    public let allowance: PageAllowance

    public init(
        console: consuming Console,
        ledgers: consuming Receiver<Sender<StoreRequest>>,
        scratches: consuming Receiver<Sender<StoreRequest>>,
        allowance: consuming PageAllowance
    ) {
        self.console = console
        self.ledgers = ledgers
        self.scratches = scratches
        self.allowance = allowance
    }
}
