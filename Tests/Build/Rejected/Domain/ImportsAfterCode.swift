// expect-error: a typed domain imports SwiftOS, the protocols and the libraries, and nothing else
// swift-format-ignore-file: OrderedImports
import SwiftOS

/// Imports another module on a line that starts with code, where a rule on the text would miss it.
let width = 1; import Synchronization

/// A lock a domain could share between its tasks outside the compiler's checks.
func makeLock() -> Mutex<Int> {
    Mutex(width)
}
