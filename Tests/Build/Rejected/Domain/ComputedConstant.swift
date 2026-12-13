// expect-error: the global or static constant shared must have a literal value in a typed domain
import SwiftOS

/// A Sendable object made once, in the heap of whichever instance of the domain touched it first.
final class Table: Sendable {
    let size = 4
}

enum Tables {
    static let shared = Table()
}
