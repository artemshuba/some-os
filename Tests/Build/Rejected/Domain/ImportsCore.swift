// expect-error: a typed domain imports someOS, the protocols and the libraries, and nothing else
import Core
import someOS

/// A test domain that starts the kernel again from inside, through the module that starts the domains.
func bootAgain() -> Never {
    kernelMain()
}
