// expect-error: type 'Note' does not conform to protocol 'Transferable'
import SwiftOS

/// Shared state of the sending domain, which lives in its heap.
actor Notebook {
    var pages = 0
}

/// A message that would carry a reference into the sender's heap: it is not plain data, so it has
/// no witness to travel with.
struct Note: Transferable {
    let notebook: Notebook
}
