import Block
import SwiftOS

/// What the scribe is started with: its console, the disk's channel, and its allowance of pages.
public struct ScribeGrant: ~Copyable, Sendable {
    /// The domain's console.
    public let console: Console

    /// Where it asks the disk.
    public let disk: Sender<BlockRequest>

    /// The pages it may take: its one buffer.
    public let allowance: PageAllowance

    public init(console: consuming Console, disk: consuming Sender<BlockRequest>, allowance: consuming PageAllowance) {
        self.console = console
        self.disk = disk
        self.allowance = allowance
    }
}
