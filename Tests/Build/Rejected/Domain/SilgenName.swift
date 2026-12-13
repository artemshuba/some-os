// expect-error: the attribute @_silgen_name is not allowed in a typed domain
import SwiftOS

/// A kernel function reached by its symbol, around every module boundary.
@_silgen_name("kernelAllocate")
func allocate()
