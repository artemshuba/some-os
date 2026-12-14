import SwiftOS

/// The kernel's ends of two channels with the domain that shows the screen, which keep its last
/// frame on the screen a while after it says the frame is shown: a kernel task receives the
/// domain's word, sleeps, then closes the channel the domain waits on, and signals ``done``.
///
/// Unchecked: the kernel lock serializes all access. The task alone uses the channels; the boot
/// thread waits on ``done`` and reads nothing.
final class ScreenHold: @unchecked Sendable {
    /// Signalled once the task let the domain go.
    let done = Event()

    /// Where the domain says its last frame is shown, until the task is done with it.
    private var shown: Receiver<Bool>?

    /// The channel the domain waits on before it ends, until the task closes it.
    private var hold: Sender<Bool>?

    /// The kernel's ends: the receiver of `shown` and the sender of `hold`.
    init(shown: consuming Receiver<Bool>, hold: consuming Sender<Bool>) {
        self.shown = consume shown
        self.hold = consume hold
    }

    /// Waits for the domain's word, or its end, then keeps its frame on the screen for `duration`,
    /// then lets it go and signals ``done``. Runs once, on the kernel's executor.
    func keep(for duration: Duration) async {
        if let receiver = shown.take() {
            _ = try? await receiver.receive()
        }

        try? await Task.sleep(for: duration)
        hold = nil
        done.signal()
    }
}
