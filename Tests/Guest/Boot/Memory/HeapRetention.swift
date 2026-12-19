#if SELFTEST_HEAP_RETENTION
    import Arch
    import Drivers
    import Support
    import someOS

    /// A fixed burst repeated on one kernel heap. Each boot starts with the same empty channel and
    /// array of slots. Keep both alive across idle samples so setup costs are visible separately.
    ///
    /// - Context: The boot thread under the kernel lock, before any driver or domain starts.
    enum HeapRetention {
        private enum Mode {
            case empty, ipc, bulk, holes, large, tail

            var name: StaticString {
                switch self {
                case .empty: "empty"
                case .ipc: "ipc"
                case .bulk: "bulk"
                case .holes: "holes"
                case .large: "large"
                case .tail: "tail"
                }
            }

            init() {
                guard let arguments = readDeviceTree().bootArguments else {
                    panic("missing retention workload")
                }

                if arguments.isString("retention=empty") {
                    self = .empty
                } else if arguments.isString("retention=ipc") {
                    self = .ipc
                } else if arguments.isString("retention=bulk") {
                    self = .bulk
                } else if arguments.isString("retention=holes") {
                    self = .holes
                } else if arguments.isString("retention=large") {
                    self = .large
                } else if arguments.isString("retention=tail") {
                    self = .tail
                } else {
                    panic("unknown retention workload")
                }
            }
        }

        /// One record at an operation boundary. The log lives on the host.
        private struct Sample {
            let mode: Mode
            let cycle: Int?

            /// Capture before the first serial write so every column describes one instant.
            func write(_ phase: StaticString, to console: inout Drivers.Console) {
                let held = KernelHoldings.now
                let identifiers = KernelHeap.boxIdentifiersInUse
                console.write("retention ")
                writeKey(to: &console)
                console.write(phase)
                writeField(held.heap.regionCount, to: &console)
                writeField(held.heap.byteCount, to: &console)
                writeField(held.heap.bytesInUse, to: &console)
                writeField(held.freePageCount, to: &console)
                writeField(held.bufferPagesInUse, to: &console)
                writeField(held.threadStacksInUse, to: &console)
                writeField(held.openSlotCount, to: &console)
                writeField(identifiers, to: &console)
                console.write("\n")
            }

            /// Ask for one contiguous frame buffer at a time without allocating any slot or device.
            func probe(writingTo console: inout Drivers.Console) {
                // Fix both sizes across runs even if the display protocol changes its maximum.
                let page = Int(PageGeometry.pageByteCount)
                probe(pages: 1920 * 1080 * 4 / page, writingTo: &console)
                probe(pages: 3840 * 2160 * 4 / page, writingTo: &console)
            }

            private func probe(pages: Int, writingTo console: inout Drivers.Console) {
                let before = KernelHoldings.now
                let identifiers = KernelHeap.boxIdentifiersInUse
                let during: KernelHoldings
                let result: StaticString

                if let run = KernelHeap.takeBufferPages(pages) {
                    during = KernelHoldings.now
                    result = " ok"
                    KernelHeap.returnBufferPages(run)
                } else {
                    during = KernelHoldings.now
                    result = " refused"
                }

                guard KernelHoldings.now == before, KernelHeap.boxIdentifiersInUse == identifiers,
                    during.heap == before.heap, during.threadStacksInUse == before.threadStacksInUse,
                    during.openSlotCount == before.openSlotCount
                else {
                    panic("retention probe changed kernel holdings")
                }

                console.write("probe ")
                writeKey(to: &console)
                console.write(decimal: pages)
                console.write(result)
                writeField(during.freePageCount, to: &console)
                writeField(during.bufferPagesInUse, to: &console)
                console.write("\n")
                write("restored", to: &console)
            }

            private func writeKey(to console: inout Drivers.Console) {
                console.write(mode.name)
                console.write(" ")

                if let cycle {
                    console.write(decimal: cycle)
                } else {
                    console.write("-")
                }

                console.write(" ")
            }

            private func writeField(_ value: Int, to console: inout Drivers.Console) {
                console.write(" ")
                console.write(decimal: value)
            }
        }

        /// The first burst, its first repeat and sixteen further cycles.
        private static let cycles = 18

        /// Independent payloads span several ordinary heap regions.
        private static let slotCount = 64

        /// Sixty-four allocations hold one MiB of payload.
        private static let smallBytes = 16 * 1024

        /// Larger replacements cannot fit into single holes left by the smaller payload.
        private static let replacementBytes = 24 * 1024

        /// One exceptional request bigger than a growth quantum.
        private static let largeBytes = 8 * 1024 * 1024

        /// Reports the cost of the fixture and of the workload separately.
        static func run(writingTo console: inout Drivers.Console) {
            let setup = Sample(mode: Mode(), cycle: nil)
            setup.write("ready", to: &console)
            measure(setup, writingTo: &console)
            setup.write("end", to: &console)
            console.write("retention complete\n")
        }

        @inline(never)
        private static func measure(_ setup: Sample, writingTo console: inout Drivers.Console) {
            let channel = DomainServices.makeChannel(
                of: UInt64.self, capacity: maximumChannelCapacity, senderHeldBy: .kernel, receiverHeldBy: .kernel)
            var slots = [[UInt8]?](repeating: nil, count: slotCount)

            guard channel.first.sendWithoutWaiting(0), channel.second.receiveWithoutWaiting() == 0 else {
                panic("retention channel warmup failed")
            }

            setup.write("base", to: &console)
            setup.probe(writingTo: &console)

            for cycle in (setup.mode == .tail ? 0 : 1)...cycles {
                let sample = Sample(mode: setup.mode, cycle: cycle)
                sample.write("before", to: &console)
                burst(sample, slots: &slots, channel: channel, writingTo: &console)
                sample.write("idle", to: &console)

                guard slots.allSatisfy({ $0 == nil }), channel.second.receiveWithoutWaiting() == nil else {
                    panic("retention fixture was not empty")
                }

                if cycle <= 1 || cycle == cycles {
                    sample.probe(writingTo: &console)
                }
            }

            // Read the fixture after the last probe, including in the empty control.
            guard slots.count == slotCount, !channel.second.isAbandoned else {
                panic("retention fixture changed")
            }
            _ = consume channel
        }

        @inline(never)
        private static func burst(
            _ sample: Sample,
            slots: inout [[UInt8]?],
            channel: borrowing Pair<Sender<UInt64>, Receiver<UInt64>>,
            writingTo console: inout Drivers.Console
        ) {
            switch sample.mode {
            case .empty:
                sample.write("held", to: &console)
            case .tail where sample.cycle == 0, .large:
                slots[0] = Array(repeating: 1, count: largeBytes)
                sample.write("held", to: &console)
                check(slots[0], count: largeBytes, value: 1)
                slots[0] = nil
            case .ipc, .tail:
                for value in 0..<maximumChannelCapacity {
                    guard channel.first.sendWithoutWaiting(UInt64(value)) else {
                        panic("retention channel refused a message")
                    }
                }

                sample.write("held", to: &console)

                for value in 0..<maximumChannelCapacity {
                    guard channel.second.receiveWithoutWaiting() == UInt64(value) else {
                        panic("retention channel lost a message")
                    }
                }
            case .bulk, .holes:
                arrays(sample, slots: &slots, writingTo: &console)
            }
        }

        private static func arrays(
            _ sample: Sample, slots: inout [[UInt8]?], writingTo console: inout Drivers.Console
        ) {
            for index in slots.indices {
                slots[index] = Array(repeating: UInt8(index + 1), count: smallBytes)
            }

            sample.write("held", to: &console)

            if sample.mode == .holes {
                for index in slots.indices where index.isMultiple(of: 2) {
                    check(slots[index], count: smallBytes, value: UInt8(index + 1))
                    slots[index] = nil
                }

                sample.write("gaps", to: &console)

                for index in slots.indices where index.isMultiple(of: 2) {
                    slots[index] = Array(repeating: UInt8(index + 1), count: replacementBytes)
                }

                sample.write("refill", to: &console)
            }

            for index in slots.indices.reversed() {
                let replaced = sample.mode == .holes && index.isMultiple(of: 2)
                check(slots[index], count: replaced ? replacementBytes : smallBytes, value: UInt8(index + 1))
                slots[index] = nil
            }
        }

        /// Read the payload after the snapshot to keep it live across the sample.
        @inline(never)
        private static func check(_ bytes: [UInt8]?, count: Int, value: UInt8) {
            guard let bytes, bytes.count == count, bytes.last == value else {
                panic("retention payload has the wrong size or last byte")
            }

            for index in stride(from: 0, to: count, by: Int(PageGeometry.pageByteCount)) {
                guard bytes[index] == value else {
                    panic("retention payload changed")
                }
            }
        }
    }
#endif
