import Store
import SwiftOS

/// What the hoarder is started with: its console, its rights to collections, and its allowance of pages.
public struct HoarderGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where its right to write each of its collections comes from, one for each life of the storage domain.
    /// They are as many as the sessions that domain keeps at once.
    public let stores: InlineArray<4, Receiver<Sender<StoreRequest>>>

    /// Where a right to the first collection comes from that says it keeps no history, which it does.
    public let contraryStores: Receiver<Sender<StoreRequest>>

    /// The pages it may take: what it reads into and writes from.
    public let allowance: PageAllowance

    public init(
        console: consuming Console,
        stores: consuming InlineArray<4, Receiver<Sender<StoreRequest>>>,
        contraryStores: consuming Receiver<Sender<StoreRequest>>,
        allowance: consuming PageAllowance
    ) {
        self.console = console
        self.stores = stores
        self.contraryStores = contraryStores
        self.allowance = allowance
    }
}
