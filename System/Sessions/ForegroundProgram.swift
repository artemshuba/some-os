#if EFI_KERNEL
    import Arch
    import Support

    /// Runs one application at a time on behalf of the command interpreter.
    enum ForegroundProgram {
        /// The boot thread owns the terminal. The child receives only a writer at handle 1.
        /// Drain before joining so a child waiting for room can finish and close its writer.
        /// - Context: Boot thread, with the scheduler running.
        static func run(_ program: BundledProgram, named name: StaticString, on console: inout BootSession) {
            let output = ConsoleChannel(name: name)
            let child = HardwareDomain.start(name, running: program, handing: [.console(output)])
            output.drain(into: &console, lineStart: nil)
            let ending = child.join()

            // The instrumented image reports even successful exits to the EFI test.
            #if !EFI_TEST
                if case .exited(status: 0) = ending { return }
            #endif
            console.write(name)
            console.write(": ")
            ending.write(to: &console)
            console.write("\n")
        }
    }
#endif
