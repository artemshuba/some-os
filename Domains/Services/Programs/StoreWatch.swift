import Store
import someOS

/// The programs' collection at the newest life of the storage domain.
///
/// A task of its own takes each right as it comes (``follow()``). The kernel keeps few for a domain that takes none,
/// and drops those past them, while the storage domain may start again any number of times before somebody asks for
/// a program.
actor StoreWatch {
    /// Where the right comes from at each life of the storage domain.
    private let rights: Receiver<Sender<StoreRequest>>

    /// Where the one task that waits for a life hears of the next.
    private let news: Receiver<Bool>

    /// Where it is told.
    private let bell: Sender<Bool>

    /// The newest life; nil before the first, and once no other will come.
    private var newest: StoreLife?

    /// How many lives there were.
    private var lifeCount = 0

    /// Whether no other life will come.
    private var hasEnded = false

    /// The watch over the lives whose rights come from `rights`.
    init(rights: consuming Receiver<Sender<StoreRequest>>) throws(ChannelError) {
        let channel = try makeChannel(of: Bool.self, capacity: 1)
        self.rights = rights
        bell = channel.first
        news = channel.second
    }

    /// Takes each right that comes in place of the last, until no other will.
    func follow() async {
        while let right = try? await rights.receive() {
            lifeCount += 1
            newest = StoreLife(right, number: lifeCount)
            await ring()
        }

        newest = nil
        hasEnded = true
        await ring()
    }

    /// The newest life after the one numbered `number`, once there is one; nil when none will come. Asked by one task
    /// at a time.
    func life(after number: Int) async -> StoreLife? {
        while !hasEnded {
            if let newest, newest.number > number {
                return newest
            }

            guard (try? await news.receive()) != nil else {
                return nil
            }
        }

        return nil
    }

    /// Says that there is news. It never waits: what was said before, and not heard, is taken back first.
    private func ring() async {
        _ = news.receiveWithoutWaiting()
        try? await bell.send(true)
    }
}
