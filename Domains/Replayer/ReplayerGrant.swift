import Store
import SwiftOS

/// What the replayer is started with: its console, its right to the traces, the one of them to replay, its rights to
/// the collections it replays that on, and its allowance of pages.
public struct ReplayerGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where its right to read the traces comes from, one for each life of the storage domain.
    public let traces: Receiver<Sender<StoreRequest>>

    /// Which trace it replays.
    public let number: Int

    /// For each collection of the trace, in order, where its right to write it comes from.
    public let collections: Receiver<Receiver<Sender<StoreRequest>>>

    /// The pages it may take: what it reads into and writes from.
    public let allowance: PageAllowance

    public init(
        console: consuming Console,
        traces: consuming Receiver<Sender<StoreRequest>>,
        number: Int,
        collections: consuming Receiver<Receiver<Sender<StoreRequest>>>,
        allowance: consuming PageAllowance
    ) {
        self.console = console
        self.traces = traces
        self.number = number
        self.collections = collections
        self.allowance = allowance
    }
}
