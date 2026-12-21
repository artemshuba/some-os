#if SELFTEST_SWIFT_APPS || SELFTEST_STACK_STARVATION
    import Arch
    import Support
    import someOS

    /// Copies a bundled program into a page buffer, as if its file had come from elsewhere.
    ///
    /// - Context: Thread, as kernel code.
    enum ImageStaging {
        private static let absentReason: StaticString = "a program to copy is not in this image"
        private static let refusedReason: StaticString = "no pages for a copy of a program"

        /// A buffer of the kernel's, paid by `account`, that starts with the file of `program`.
        static func copy(of program: BundledProgram, paidBy account: PageAccount) -> PageBuffer {
            guard let file = program.bytes else {
                panic(absentReason)
            }

            let allowance = DomainServices.mintAllowance(over: account, heldBy: .kernel)
            let pageCount = (file.byteCount + PageBuffer.pageByteCount - 1) / PageBuffer.pageByteCount

            guard var buffer = try? allowance.take(pages: pageCount) else {
                panic(refusedReason)
            }

            buffer.withMutableBytes { bytes in
                for offset in 0..<file.byteCount {
                    bytes[offset] = file.byte(at: offset)
                }
            }

            return buffer
        }
    }
#endif
