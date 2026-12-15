// expect-error: a typed domain imports SwiftOS, the protocols and the libraries, and nothing else

import Support
import SwiftOS

/// Reaches the kernel's own library, which a domain is never given.
func pageSize() -> UInt64 {
    PageGeometry.pageByteCount
}
