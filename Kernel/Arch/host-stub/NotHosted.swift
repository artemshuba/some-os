/// Stops the program: the stub `Arch` declares the machine's interface so that the modules above it
/// can be built for the host, and runs nothing.
func notHosted() -> Never {
    preconditionFailure("the stub Arch runs nothing")
}
