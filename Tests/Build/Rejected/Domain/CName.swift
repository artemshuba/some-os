// expect-error: the attribute @c is not allowed in a typed domain
import SwiftOS

/// A function exported under a C name, which could replace one of the kernel's.
@c(free)
func release(_ word: Int) {}
