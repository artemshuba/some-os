// expect-error: a typed domain imports someOS, the protocols and the libraries, and nothing else

import Support
import someOS

/// Reaches the kernel's own library, which a domain is never given.
func pageSize() -> UInt64 {
    PageGeometry.pageByteCount
}
