#if SELFTEST_NET
    import Ethernet

    /// A single DMA account allocates TX first and then the eight RX slots. Record only
    /// account-relative page numbers so a diagnostic cannot keep frames alive over reset.
    struct NetworkObservations {
        private var longPages: [Int] = []
        private(set) var reusedAfterLongFrame = false
        private(set) var distinctDirections = true

        mutating func collect(_ queue: Int, _ number: Int, _ written: Int) {
            if queue == 1 {
                if number != 1 || written != 0 { distinctDirections = false }
                return
            }

            if number == 1 { distinctDirections = false }
            if written == VirtioNetHeader.size + EthernetFrame.maximumBytes && !longPages.contains(number) {
                longPages.append(number)
            }

            if written == VirtioNetHeader.size + 60 && longPages.contains(number) {
                reusedAfterLongFrame = true
            }
        }
    }
#endif
