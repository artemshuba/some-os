import Store
import someOS
#if SITE_TEST
    import SiteFormat
#endif

/// The right to the published site at one life of the storage domain.
///
/// A class: a task that asks keeps it while another replaces it.
final class SiteStore: Sendable {
    /// The collection of the site.
    let store: Store

    #if SITE_TEST
        /// The right itself, to ask for what ``Store`` has no way to.
        private let requests: Sender<StoreRequest>
    #endif

    /// The right `requests`.
    init(_ requests: consuming Sender<StoreRequest>) throws(ChannelError) {
        #if SITE_TEST
            self.requests = try requests.duplicate()
        #endif

        store = Store(requests)
    }

    #if SITE_TEST
        /// Whether the storage domain refuses every way to change the collection, a transaction as well as each
        /// change asked of a session that reads.
        func refusesChanges() async -> Bool {
            do throws(StoreError) {
                _ = try await store.begin()
                return false
            } catch {
                guard error == .readOnly else { return false }
            }

            do throws(ChannelError) {
                let answers = try makeChannel(of: StoreReply.self, capacity: 1)
                try await requests.send(StoreRequest(.read, replyingOn: answers.first))
                var reply = try await answers.second.receive()

                guard let session = reply.session.take() else { return false }

                for operation in [.put, .set, .remove, .rename, .writeRun, .truncate, .restore, .commit]
                    as [SessionOperation]
                {
                    let answers = try makeChannel(of: SessionReply.self, capacity: 1)
                    try await session.send(
                        SessionRequest(operation, name: SiteManifest.entryName, replyingOn: answers.first))

                    guard try await answers.second.receive().result == .readOnly else { return false }
                }

                return true
            } catch {
                return false
            }
        }
    #endif
}
