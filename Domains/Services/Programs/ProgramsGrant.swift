import ProgramLibrary
import Store
import someOS

/// What the programs domain is started with: the right to read the disk's programs, pages for their images, and the
/// session's questions. It has no console and no right to start anything.
public struct ProgramsGrant: ~Copyable, Sendable {
    /// Where the right to the programs' collection comes at each life of the storage domain, which comes once. It
    /// closes once no other life will start.
    public let storage: Receiver<Receiver<Sender<StoreRequest>>>

    /// The pages it may take, ``Programs/allowancePages``: images on their way to a box count until they are loaded.
    public let allowance: PageAllowance

    /// What the session asks. The domain ends when it closes.
    public let requests: Receiver<ProgramRequest>

    public init(
        storage: consuming Receiver<Receiver<Sender<StoreRequest>>>,
        allowance: consuming PageAllowance,
        requests: consuming Receiver<ProgramRequest>
    ) {
        self.storage = storage
        self.allowance = allowance
        self.requests = requests
    }
}
