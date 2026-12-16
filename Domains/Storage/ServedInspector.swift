import Store
import SwiftOS

/// Somebody with the right to have the whole store read and checked, for the task that serves them.
///
/// A class, as ``ServedClient``.
final class ServedInspector: Sendable {
    /// What is asked.
    let requests: Receiver<InspectionRequest>

    /// The inspector who asks on `requests`.
    init(_ requests: consuming Receiver<InspectionRequest>) {
        self.requests = requests
    }
}
