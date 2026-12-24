import Store
import someOS

/// Where the web server gets its right to read the published site, at each life of the storage domain. It closes
/// when no other life will come.
public typealias SiteRights = Receiver<Sender<StoreRequest>>
