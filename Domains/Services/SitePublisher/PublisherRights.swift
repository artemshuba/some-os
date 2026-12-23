import Store
import someOS

/// Where the publisher gets its right to change the published site, at each life of the storage domain. It closes
/// when no other life will come.
public typealias PublisherRights = Receiver<Sender<StoreRequest>>
