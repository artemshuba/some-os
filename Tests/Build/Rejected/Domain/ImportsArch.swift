// expect-error: a typed domain imports someOS, the protocols and the libraries, and nothing else
import Arch
import someOS

/// A test domain that powers the machine off itself, through the layer only the kernel is built on.
func stopEverything() -> Never {
    Machine.powerOff()
}
