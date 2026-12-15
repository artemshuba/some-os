import Store

/// A client the kernel introduced, for the task that serves it.
///
/// A class, since a task's closure cannot take a capability with it: it holds one that does.
final class ServedClient: Sendable {
    /// The client's right, and its requests.
    let client: StoreClient

    /// The client `client`.
    init(_ client: consuming StoreClient) {
        self.client = client
    }
}
