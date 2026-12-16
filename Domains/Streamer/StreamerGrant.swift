import Store
import SwiftOS

/// What the streamer is started with: its console, its right to a collection, and its allowance of pages.
public struct StreamerGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where its right to write its collection comes from, one for each life of the storage domain.
    public let stores: Receiver<Sender<StoreRequest>>

    /// The pages it may take: what it reads into and writes from.
    public let allowance: PageAllowance

    public init(
        console: consuming Console,
        stores: consuming Receiver<Sender<StoreRequest>>,
        allowance: consuming PageAllowance
    ) {
        self.console = console
        self.stores = stores
        self.allowance = allowance
    }
}
