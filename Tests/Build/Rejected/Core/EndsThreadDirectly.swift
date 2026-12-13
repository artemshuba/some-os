// expect-error: 'exit' is inaccessible due to 'private' protection level
/// Ends a thread from inside its body, which would abandon the body's frames: their releases and
/// `defer`s would never run. Compiled with the kernel's flags inside `Core`, this file must fail:
/// `Scheduler.exit()` is private, and a thread ends by returning from its body.
///
/// `make test-fixture` compiles it with Core's sources and expects the error on its first line.
/// With the call replaced by a `return` it compiles cleanly. It is never part of the kernel.
func endThreadDirectly() {
    Scheduler.spawn("ender") {
        Scheduler.exit()
    }
}
