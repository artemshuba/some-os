// expect-error: consumed more than once
import Drivers

/// Completes one acknowledged interrupt twice, which would end an interrupt the controller may by
/// then have handed out again. Compiled with the kernel's flags, this file must fail: `complete`
/// consumes the ``AcknowledgedInterrupt`` that `acknowledge` returned, so the second use of it is
/// refused.
///
/// `make test-fixture` compiles it as far as SIL, where ownership is checked, and expects the error
/// on its first line. Without the second `complete` it compiles cleanly. It is never part of the
/// kernel.
public func completeTwice(_ controller: inout InterruptController) {
    guard let interrupt = controller.acknowledge() else {
        return
    }

    controller.complete(interrupt)
    controller.complete(interrupt)
}
