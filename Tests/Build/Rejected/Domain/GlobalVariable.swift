// expect-error: is not concurrency-safe because it is nonisolated global shared mutable state
import SwiftOS

/// A global every instance of the domain would share.
var visits = 0
