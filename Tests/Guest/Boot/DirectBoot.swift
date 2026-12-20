#if SELFTEST_WAKE_LATENCY
    /// The timing kernel runs without any other demonstration.
    typealias DirectBoot = WakeLatency
#elseif !(EFI_KERNEL || GRAPHICS_DEMO)
    import Drivers

    /// The direct boot, which the direct test image and its self-test variants run once the cores have
    /// started: the focused storage test when the command line asks for one, or else every
    /// demonstration in turn and then the variant's own ending.
    ///
    /// - Context: The boot thread, after the cores have started.
    enum DirectBoot {
        /// Runs the direct boot on `machine`, whose first `coreCount` cores run, and ends the boot.
        ///
        /// The retention kernel runs only its selected burst workload. In other builds a focused
        /// storage test runs alone. Otherwise the demonstrations run in order, then the
        /// variant's ending: `-D SELFTEST_THREAD_OVERFLOW` overflows a thread's stack,
        /// `-D SELFTEST_TASK_SWITCH` switches threads from a task, and `-D SELFTEST_CONSOLE_WRITERS`,
        /// `-D SELFTEST_SWIFT_APPS` and `-D SELFTEST_STACK_STARVATION` run their scenarios before the
        /// pass marker, which the plain direct boot prints at once.
        ///
        /// - Context: The boot thread. Never returns.
        static func run(on machine: consuming DiscoveredMachine, cores coreCount: Int) -> Never {
            #if SELFTEST_HEAP_RETENTION
                HeapRetention.run(writingTo: &machine.console)
                endBoot(writingTo: machine.console)
            #else
                demonstrate(on: machine, cores: coreCount)
            #endif
        }

        private static func demonstrate(on machine: consuming DiscoveredMachine, cores coreCount: Int) -> Never {
            // Only the direct test image accepts a focused run. Normal boots exercise every driver.
            if let test = StorageTest() {
                test.run(over: machine.block, writingTo: &machine.console)
                endBoot(writingTo: machine.console)
            }

            CoresDemonstration.run(onCores: coreCount, writingTo: &machine.console)
            HeapDemonstration.run(writingTo: &machine.console)
            ThreadDemonstration.run(writingTo: &machine.console)
            TaskDemonstration.run(writingTo: &machine.console)
            DomainDemonstration.run(onCores: coreCount, writingTo: &machine.console)
            TypedDomainDemonstration.run(writingTo: &machine.console)
            ChannelDemonstration.run(writingTo: &machine.console)
            ContainmentDemonstration.run(writingTo: &machine.console)
            SupervisionDemonstration.run(writingTo: &machine.console)
            DeadlineDemonstration.run(writingTo: &machine.console)
            ClockDemonstration.run(over: machine.clock, writingTo: &machine.console)
            BufferDemonstration.run(writingTo: &machine.console)
            DriverDemonstration.run(
                entropy: machine.entropy, block: machine.block, gpu: machine.gpu, writingTo: &machine.console)

            #if SELFTEST_THREAD_OVERFLOW
                ThreadDemonstration.overflowAThreadStack()
            #elseif SELFTEST_TASK_SWITCH
                TaskDemonstration.switchThreadsFromATask()
            #elseif SELFTEST_CONSOLE_WRITERS
                ConsoleWritersDemonstration.run(writingTo: &machine.console)
                AbsentProgramDemonstration.run(writingTo: &machine.console)
                endBoot(writingTo: machine.console)
            #elseif SELFTEST_SWIFT_APPS
                ApplicationsDemonstration.run(writingTo: &machine.console)
                endBoot(writingTo: machine.console)
            #elseif SELFTEST_STACK_STARVATION
                StarvationDemonstration.run(writingTo: &machine.console)
                endBoot(writingTo: machine.console)
            #else
                endBoot(writingTo: machine.console)
            #endif
        }
    }
#endif
