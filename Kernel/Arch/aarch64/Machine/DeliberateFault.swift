#if SELFTEST_DELIBERATE_FAULT
    /// A fault the boot tests make the kernel take on purpose, one for each way the kernel's
    /// mappings refuse an access. Compiled only into the self-test kernels that take one, which the
    /// Makefile builds with `-DSELFTEST_DELIBERATE_FAULT` beside the condition that picks the fault.
    public enum DeliberateFault {
        /// A read in the upper half, which the translation control closes: a translation fault at
        /// level 0. It is read with SP pointing there too, so the report also proves the fault
        /// stack.
        case readUnmapped

        /// A read near address zero, as through a null pointer: nothing maps the first 2 MiB, so a
        /// translation fault at level 2.
        case readNull

        /// A write to the kernel's code, which is mapped read-only: a permission fault.
        case writeCode

        /// A branch to an instruction in the kernel's data, which is never executable: a permission
        /// fault on the instruction fetch.
        case executeData

        /// A push below the boot stack's bottom, into the unmapped guard page under it.
        case overflowStack
    }
#endif
