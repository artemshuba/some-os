#if SELFTEST_NET
    import Drivers
    import NetworkDevice
    import NetworkLink
    import Support
    import someOS

    /// Serial coordinates the isolated Ethernet peer. Only the test client sees frame data.
    /// - Context: Boot thread under the kernel lock. Each wait yields to the domain threads.
    enum NetworkDemonstration {
        static func run(over device: consuming VirtioDomainDevice?, writingTo console: inout Drivers.Console) {
            guard let device else {
                console.writeDiagnostic("net: no interface\n")
                return
            }

            let before = KernelHoldings.now
            guard refusedPartialSetup(device.transport), KernelHeap.bufferPagesInUse == before.bufferPagesInUse else {
                console.writeDiagnostic("net: partial setup did not unwind\n")
                return
            }

            let port: VirtioPort

            do {
                port = try VirtioPort(opening: device)
            } catch {
                console.writeDiagnostic("net: refused: ")
                console.write(error.reason)
                console.write("\n")
                return
            }

            console.writeDiagnostic("net: features ")
            console.write(hex: port.features.rawValue)
            console.write(" queues ")
            for size in port.sizes {
                console.write(decimal: size)
                console.write(" ")
            }
            console.write("\n")

            let address = try? port.networkAddress()
            guard let address, stopWhileIdle(port) else {
                console.writeDiagnostic("net: idle stop did not return every RX page and wait\n")
                return
            }

            let warm = KernelHoldings.now
            guard exchange(port, address: address, console: &console) else { return }
            guard IPv4Demonstration.run(port, console: &console) else { return }
            let clean = KernelHoldings.now
            guard warm.freePageCount == clean.freePageCount, warm.bufferPagesInUse == clean.bufferPagesInUse,
                warm.threadStacksInUse == clean.threadStacksInUse, warm.openSlotCount == clean.openSlotCount
            else {
                console.writeDiagnostic("net: resources changed after warmup\n")
                return
            }

            _ = consume port
            let after = KernelHoldings.now
            guard before.bufferPagesInUse == after.bufferPagesInUse, before.openSlotCount == after.openSlotCount,
                before.threadStacksInUse == after.threadStacksInUse, DomainRegistry.everyLineIsAtRest
            else {
                console.writeDiagnostic("net: leaked resources\n")
                return
            }

            console.writeDiagnostic("net: stopped, faulted, restarted, all pages, slots, stacks and lines returned\n")
        }

        /// Supply only the RX page. The real first queue becomes ready before TX setup
        /// refuses, so the page cannot be returned until status reads zero.
        private static func refusedPartialSetup(_ transport: borrowing VirtioTransport) -> Bool {
            guard let page = KernelHeap.takeBufferPages(1) else { return false }
            let refused: Bool
            var queues: [SplitQueue] = []

            do {
                _ = try transport.bringUp(ringsAt: UInt(page.first.rawValue), pageCount: page.count, queues: &queues)
                refused = false
            } catch {
                refused = error == .noRings && transport.isReset
            }

            if !transport.isReset { transport.reset() }
            KernelHeap.returnBufferPages(page)
            return refused
        }

        private static func stopWhileIdle(_ port: VirtioPort) -> Bool {
            let life = NetworkLife()
            let supervisor = Supervisor(TypedDomain(name: NetworkDevice.name))
            supervisor.start(NetworkDevice.self) { life.start($0, port: port, exchange: false) }
            let waiting = until { port.line.waiterCount == NetworkDevice.receiveCount }
            supervisor.stop()
            supervisor.join()
            let peer = life.client.join()
            return waiting && supervisor.recentEndings.first?.isStop == true && peer.isFinish
                && port.buffersTakenBack == NetworkDevice.receiveCount && port.isQuiet && life.balanced
        }

        private static func exchange(_ port: VirtioPort, address: UInt64, console: inout Drivers.Console) -> Bool {
            let before = KernelHoldings.now
            let fault = NetworkLife()
            let live = NetworkLife()
            // A fresh grant must preserve the configured limit even when neither life fills its slots.
            let slotLimit = TypedDomain.standardSlotLimit + 1
            let supervisor = Supervisor(TypedDomain(name: NetworkDevice.name, slotLimit: slotLimit))
            var starts = 0
            var reset = false

            supervisor.start(NetworkDevice.self) { driver in
                starts += 1
                port.observations = NetworkObservations()
                port.faultOnTransmit = starts == 1
                if starts == 1 { return fault.start(driver, port: port, exchange: false) }

                reset =
                    port.isQuiet && fault.dma.pagesInUse == 0
                    && port.buffersTakenBack == 2 * NetworkDevice.receiveCount + 1
                return live.start(driver, port: port, exchange: true)
            }

            guard until({ port.line.waiterCount == NetworkDevice.receiveCount }) else {
                console.writeDiagnostic("net: missing fault-round receivers\n")
                return false
            }

            console.writeDiagnostic("net: fault-ready\n")
            guard until({ starts >= 2 }), starts == 2, reset, fault.client.join().isFinish,
                fault.verifyCopy(address: address), fault.balanced
            else {
                console.writeDiagnostic("net: reset or copy failed\n")
                return false
            }

            guard supervisor.domain.slotLimit == slotLimit else {
                console.writeDiagnostic("net: restart changed the slot limit\n")
                return false
            }

            guard let initial = receipt(live), initial.transmitted == 1, initial.address == address,
                until({ port.line.waiterCount == NetworkDevice.receiveCount })
            else {
                console.writeDiagnostic("net: missing first TX or RX wait\n")
                return false
            }

            let interrupts = InterruptPath.servedLineInterrupts
            let posted = port.postedReceives
            console.writeDiagnostic("net: active slots ")
            console.write(decimal: DomainRegistry.openSlotCount - before.openSlotCount)
            console.write(" DMA pages ")
            console.write(decimal: live.dma.pagesInUse)
            console.write(" RX waiters ")
            console.write(decimal: port.line.waiterCount)
            console.write("\n")
            console.writeDiagnostic("net: waiting\n")
            guard let batch = receipt(live), batch.received == 256, batch.transmitted == 257,
                InterruptPath.servedLineInterrupts > interrupts
            else {
                console.writeDiagnostic("net: incomplete exchange\n")
                return false
            }

            guard let page = port.observations.retainedPage, port.observations.reusedAfterLongFrame else {
                console.writeDiagnostic("net: no short frame on the retained frame's DMA page\n")
                return false
            }

            console.writeDiagnostic("net: short frame reused first RX page ")
            console.write(decimal: page)
            console.write("\n")
            console.writeDiagnostic("net: pause\n")
            guard until({ port.postedReceives == posted + 264 && port.line.waiterCount == NetworkDevice.receiveCount }),
                live.delivery.pagesInUse == NetworkDevice.deliveryCount, live.resume?.sendWithoutWaiting(true) == true,
                let reply = receipt(live), reply.received == 265, reply.dropped == 4, reply.transmitted == 260
            else {
                console.writeDiagnostic("net: overload recovery failed\n")
                return false
            }

            console.writeDiagnostic("net: receiver closed\n")
            guard until({ port.postedReceives == posted + 273 && port.line.waiterCount == NetworkDevice.receiveCount })
            else {
                console.writeDiagnostic("net: stranded RX slots after receiver closed, waiters ")
                console.write(decimal: port.line.waiterCount)
                console.write("\n")
                return false
            }

            console.writeDiagnostic("net: one more\n")
            guard until({ port.postedReceives == posted + 274 && port.line.waiterCount == NetworkDevice.receiveCount }),
                live.delivery.pagesInUse == 0, live.resume?.sendWithoutWaiting(true) == true,
                let final = receipt(live), final.received == 274, final.dropped == 13, final.transmitted == 261
            else {
                console.writeDiagnostic("net: traffic after receiver closed failed\n")
                return false
            }

            supervisor.join()
            let endings = supervisor.recentEndings
            guard live.client.join().isFinish, endings.count == 2,
                case .faultedInCode(.runTimeCheckFailed) = endings[0], endings[1].isFinish,
                live.balanced, port.isQuiet, port.overlappingHeads > 0,
                port.observations.distinctDirections,
                before.bufferPagesInUse == KernelHeap.bufferPagesInUse
            else {
                console.writeDiagnostic("net: bad lifetime\n")
                return false
            }

            console.writeDiagnostic("net: RX 274 delivered 261 dropped 13 TX 261 untouched ")
            console.write(decimal: final.untouchedCounts)
            console.write(" overlaps ")
            console.write(decimal: port.overlappingHeads)
            console.write(" interrupts ")
            console.write(decimal: InterruptPath.servedLineInterrupts - interrupts)
            console.write("\n")
            return true
        }

        private static func receipt(_ life: NetworkLife) -> LinkReport? {
            var report: LinkReport?
            _ = until {
                report = life.result?.receiveWithoutWaiting()
                return report != nil || life.result?.isAbandoned == true
            }
            return report
        }

        /// A broken driver should identify the stage before the outer QEMU timeout fires.
        private static func until(_ ready: () -> Bool) -> Bool {
            for _ in 0..<(10 * BootTicks.ticksPerSecond) {
                if ready() { return true }
                Scheduler.sleep(ticks: 1)
            }
            return false
        }
    }
#endif
