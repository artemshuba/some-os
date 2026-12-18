#if SELFTEST_DOMAIN_STOPS
    import Support

    /// A sink that keeps nothing: what the stopped domains write, hundreds of times over.
    struct DiscardedOutput: ByteSink {
        mutating func write(_ byte: UInt8) {}
    }
#endif
