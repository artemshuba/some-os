#if SELFTEST_NET || SELFTEST_TCP
    import Ethernet

    /// A single DMA account allocates TX first and then the eight RX slots. Record only
    /// account-relative page numbers so a diagnostic cannot keep frames alive over reset.
    struct NetworkObservations {
        private(set) var retainedPage: Int?
        private(set) var reusedAfterLongFrame = false
        private(set) var distinctDirections = true

        mutating func collect(_ queue: Int, _ number: Int, _ written: Int) {
            if queue == 1 {
                if number != 1 || written != 0 { distinctDirections = false }
                return
            }

            if number == 1 { distinctDirections = false }

            // The first request arrives alone. Its copy is the one the client retains.
            if retainedPage == nil && written == VirtioNetHeader.size + EthernetFrame.maximumBytes {
                retainedPage = number
            }

            if written == VirtioNetHeader.size + 60 && retainedPage == number {
                reusedAfterLongFrame = true
            }
        }
    }
#endif
