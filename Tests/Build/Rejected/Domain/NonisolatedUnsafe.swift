// expect-error: unsafe code is not allowed in a typed domain
import SwiftOS

/// A global every instance of the domain would share, which the compiler allows once exempted.
nonisolated(unsafe) var visits = 0
