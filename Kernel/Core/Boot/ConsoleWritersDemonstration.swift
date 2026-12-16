#if SELFTEST_CONSOLE_WRITERS
    import Drivers
    import Support

    /// Two writers waiting for a full console channel. Neither ends its line, so the reader cannot
    /// show their bytes until both have closed. One drain must let both finish.
    ///
    /// - Context: The boot thread of the console writers test, after the scheduler starts.
    enum ConsoleWritersDemonstration {
        /// What the reader and observer tell each other under the kernel lock.
        private final class Observation {
            /// Whether the second writer should leave even though there is no room.
            var shouldStop = false

            /// The first writer finished and the second still waited.
            var neededAnotherWake = false
        }

        /// Fills the channel, queues both writers and lets the reader run.
        static func run(writingTo console: inout Console) {
            let channel = fullChannel()
            let first = waitingWriter(on: channel, writing: UInt8(ascii: "a"))
            let second = waitingWriter(on: channel, writing: UInt8(ascii: "b"))
            let observation = Observation()

            // Once the first has returned, the second is ready or finished. Rescue a stranded writer
            // so the test reports what happened instead of running to its timeout.
            let observer = Scheduler.spawn("observer") {
                first.join()

                if second.state == .waiting {
                    observation.neededAnotherWake = true
                    channel.interruptWriter()
                }
            }

            channel.drain(into: &console, lineStart: "SwiftOS: ")
            observer.join()
            second.join()
            console.write(
                observation.neededAnotherWake
                    ? "SwiftOS: console: second writer still waiting after the first finished\n"
                    : "SwiftOS: console: one drain woke both writers\n")
            stopSecond(writingTo: &console)
        }

        /// The stop is for the writer at the back. It must leave before the reader takes any bytes.
        private static func stopSecond(writingTo console: inout Console) {
            let channel = fullChannel()
            let observation = Observation()
            let first = waitingWriter(on: channel, writing: UInt8(ascii: "a"))
            let second = waitingWriter(
                on: channel, writing: UInt8(ascii: "b"), stoppingWhen: { observation.shouldStop })
            observation.shouldStop = true
            channel.interruptWriter()

            if second.state == .waiting {
                console.write("SwiftOS: console: stop missed the second writer\n")
                channel.interruptWriter()
            } else {
                console.write("SwiftOS: console: stop reached the second writer\n")
            }

            second.join()
            channel.drain(into: &console, lineStart: "SwiftOS: ")
            first.join()
        }

        /// A channel with two open writers and no room left.
        private static func fullChannel() -> ConsoleChannel {
            let channel = ConsoleChannel(name: "writers")
            channel.openWriter()
            channel.openWriter()
            let byte = [UInt8(ascii: ".")]

            while channel.write(byte.span, stoppingWhen: { true }) > 0 {}

            return channel
        }

        /// Starts a writer and waits until it blocks for room under the kernel lock.
        private static func waitingWriter(
            on channel: ConsoleChannel, writing byte: UInt8, stoppingWhen shouldStop: @escaping () -> Bool = { false }
        ) -> KernelThread {
            let full = Event()
            let writer = Scheduler.spawn("writer") {
                let bytes = [byte]
                channel.write(bytes.span) {
                    full.signal()
                    return shouldStop()
                }
                channel.closeWriter()
            }

            full.wait()
            return writer
        }
    }
#endif
