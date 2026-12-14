// expect-error: initializer is inaccessible due to 'package' protection level
import SwiftOS

/// Makes an attached buffer of a page without the kernel, so that a request could name its memory
/// entries though no device keeps it. Only `VirtioDevice.attach` makes one, so this must not
/// compile.
func attachWithoutTheKernel(_ page: consuming PageBuffer) -> AttachedBuffer {
    AttachedBuffer(page)
}
