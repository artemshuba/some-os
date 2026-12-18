import Arch
import Clock
import Drivers
import Support

/// The message the kernel prints when it has booted as far as it can.
///
/// Part of the boot-test interface: `Tests/Boot/boot-test.sh` matches the system prefix and
/// this message together as its `PASS_MARKER`.
private let bootPassMarker: StaticString = "BOOT PASS"

/// The start of the banner line, which every kernel prints once Swift runs, before the line says
/// where the kernel runs.
///
/// Part of the boot-test interface: the hang test requires this text after the system prefix,
/// `BANNER_LINE_START` in the Makefile, so a kernel that hangs before Swift runs does not pass for
/// the deliberate halt. Change both together.
private let bannerLineStart: StaticString = "running on "

/// The start of the translation line, which follows the banner and says how the kernel's image is
/// mapped.
///
/// Part of the boot-test interface: the boot test requires a line that starts with this text and
/// the image's first address, `TRANSLATION_LINE_START` in the Makefile. Change both together.
private let translationLineStart: StaticString = "translation on: "

/// The start of the memory line, before the stretch of RAM the device tree describes.
///
/// Part of the boot-test interface: the boot and memory tests require a line that starts with this
/// text and the stretch, `BOOT_MEMORY_LINE` and `LARGER_MEMORY_LINE` in the Makefile. Change them
/// together.
private let memoryLineStart: StaticString = "memory "

/// What the memory line says when the device tree describes no memory.
private let memoryNotDescribed: StaticString = "not described"

/// The start of the page line, which follows the memory line and says how many page frames the RAM
/// holds and how many are free.
///
/// Part of the boot-test interface: the boot and memory tests require the whole line, `page-line`
/// in the Makefile, with the counts computed from the image. Change both together.
private let pageLineStart: StaticString = "page frames: "

/// The reason the kernel built with `-D SELFTEST_PANIC` gives for its deliberate panic.
///
/// Part of the boot-test interface: the panic test accepts a panic with exactly this reason,
/// `SELFTEST_PANIC_REASON` in the Makefile, and no other. Change both together.
private let deliberatePanicReason: StaticString = "deliberate panic for the boot test"

/// The first Swift code to run. The bottom layer calls it once, on the boot stack.
///
/// It takes the boot's one authority over the machine, opens the early console with the
/// authority's grant for it, checks that the machine started the kernel in a state it supports,
/// and says where it runs. Then it reads the device tree and takes from it what the machine has,
/// up to a ticking timer whose interrupts the handler serves (`discoverMachine`), checks the bundle
/// (`HardwareDomain.verifyBundle`), becomes the boot thread (`Scheduler.start`), starts the executor
/// and checks the timers on the other cores.
/// EFI transfers the console to `ProductBoot`, which stays up. The direct profile runs the
/// demonstrations, prints the boot test's pass marker and powers the machine off.
///
/// Self-test variants end otherwise, so the boot tests can show that each ending is told apart from
/// a pass: `-D SELFTEST_HANG`, `-D SELFTEST_TRAP` and `-D SELFTEST_FAULT` hang, fail a run-time
/// check or fault the CPU after the banner, and `-D SELFTEST_FAULT_NULL`, `_WRITE`, `_EXECUTE` and
/// `_OVERFLOW` take the other faults the kernel's mappings make; `-D SELFTEST_SECOND_OWNER` claims
/// the console a second time; `-D SELFTEST_THREAD_OVERFLOW` overflows a thread's stack after the
/// demonstrations; `-D SELFTEST_DOMAIN_STOPS` sweeps stops of typed domains in place of the
/// demonstrations; `-D SELFTEST_PANIC` panics in place of the pass marker.
///
/// - Context: Early boot. Never returns.
@c(kernelMain)
public func kernelMain() -> Never {
    // The boot stub mapped only the kernel's own memory; no console, and so no panic, works before
    // this.
    Machine.prepareEarlyConsole()

    // Nothing else may take the authority, so finding it gone means the kernel's own wiring is
    // wrong. The panic still prints: it takes the console over without a grant.
    guard let authority = BootAuthority.takeOnce() else {
        panic("the boot authority was already taken")
    }

    var console = EarlyConsole.open(authority.earlyConsole)
    verifyStartState()

    // The boot core runs kernel code from here, so it holds the kernel lock; no other core runs yet.
    KernelLock.acquire()
    writeBanner(to: &console)

    #if SELFTEST_HANG
        Machine.halt()
    #elseif SELFTEST_TRAP
        // A failed run-time check, which the compiler turns into a trap instruction: the trap test
        // requires the fault line of a failed run-time check, whose pc is this line.
        preconditionFailure("deliberate trap for the boot test")
    #elseif SELFTEST_FAULT
        // Half a line, then a CPU fault: the fault test requires this exact text as a line of its
        // own, then the fault line of a data abort.
        console.writeDiagnostic("about to read ")
        Machine.faultOnPurpose(.readUnmapped)
    #elseif SELFTEST_EARLY_ALLOCATION
        // An array whose size the compiler cannot know, before the heap exists: the early-allocation
        // test requires the heap's panic.
        let early = Array(repeating: UInt64(1), count: Int(InterruptPath.tickCount) + 1)
        console.write(decimal: early.reduce(0, +))
        Machine.halt()
    #elseif SELFTEST_FAULT_NULL
        Machine.faultOnPurpose(.readNull)
    #elseif SELFTEST_FAULT_WRITE
        Machine.faultOnPurpose(.writeCode)
    #elseif SELFTEST_FAULT_EXECUTE
        Machine.faultOnPurpose(.executeData)
    #elseif SELFTEST_FAULT_OVERFLOW
        Machine.faultOnPurpose(.overflowStack)
    #else
        var machine = discoverMachine(
            with: authority.devices, memory: authority.memory, timer: authority.timer, replacing: console)
        HardwareDomain.verifyBundle()
        Scheduler.start()
        KernelExecutor.start()

        // Before any capability exists: dropping or sending one calls the services, the kernel's own
        // capabilities included, whether or not a domain has started.
        DomainServices.install()
        BootTicks.wait(writingTo: &machine.console)
        let coreCount = CoreStartup.run(writingTo: &machine.console)

        #if EFI_KERNEL
            ProductBoot.run(
                writingTo: machine.console, cores: coreCount, memoryMiB: machine.memoryMiB,
                keyboard: KeyboardInput(machine.keyboard), gpu: machine.gpu)
        #elseif SELFTEST_NET
            NetworkDemonstration.run(over: machine.network, writingTo: &machine.console)
            endBoot(writingTo: machine.console)
        #elseif GRAPHICS_DEMO
            GraphicsBoot.run(over: machine.gpu, writingTo: &machine.console)
            endBoot(writingTo: machine.console)
        #elseif SELFTEST_DOMAIN_STOPS
            DomainStopsDemonstration.run(over: machine.entropy, writingTo: &machine.console)
            endBoot(writingTo: machine.console)
        #else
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
        #endif
    #endif
}

// MARK: - Before the device tree

/// Checks that the machine started the kernel in a state it supports, and panics with what is
/// wrong otherwise.
///
/// - Context: Early boot.
private func verifyStartState() {
    do {
        try Machine.verifyStartState()
    } catch {
        panic(error.reason)
    }
}

/// Writes the banner line: where the kernel runs.
///
/// - Context: Early boot.
private func writeBanner(to console: inout Console) {
    console.writeDiagnostic(bannerLineStart)
    Machine.writeDescription(to: &console)
    console.write("\n")
    console.writeDiagnostic(translationLineStart)
    Machine.writeTranslation(to: &console)
    console.write("\n")
}

// MARK: - From the device tree

/// Reads the device tree and takes from it what the machine has; returns the discovered console.
///
/// The device tree is checked, the firmware's conduit taken from it, and the inventory of its
/// devices made with the authority's `grant`. The discovered console then takes the place of
/// `earlyConsole`, and the memory and page lines say how much RAM the tree describes. The interrupt
/// controller and the timer's line are taken from the inventory and the timer with `timerGrant`
/// (`BootTicks.prepare`). The direct profile claims the clock and the devices for the driver
/// demonstrations. The EFI profile resets the inherited queues and keeps only the console.
/// Last, the heap takes the memory, then the timer begins to tick (`BootTicks.start`).
///
/// - Context: Early boot; interrupts are unmasked when it returns.
private func discoverMachine(
    with grant: consuming DeviceGrant,
    memory memoryGrant: consuming MemoryGrant,
    timer timerGrant: consuming TimerGrant,
    replacing earlyConsole: consuming Console
) -> DiscoveredMachine {
    let tree = readDeviceTree()
    adoptFirmware(describedBy: tree)
    var memory = adoptMemory(memoryGrant, ram: tree.memory)

    var devices = DeviceInventory(grant, describedBy: tree)
    var console = discoverConsole(in: &devices, mappingInto: &memory, replacing: earlyConsole)

    #if SELFTEST_SECOND_OWNER
        // The one console node is claimed already, so the inventory must refuse a second owner:
        // the second-owner test requires the panic of a device the tree does not have.
        console = discoverConsole(in: &devices, mappingInto: &memory, replacing: console)
    #endif

    writeMemoryLine(tree.memory, to: &console)
    #if EFI_TEST
        console.writeDiagnostic("boot tables used: ")
        console.write(decimal: memory.exerciseBootFrames())
        console.write("\n")
    #endif
    writePageLine(of: memory, to: &console)
    let tickDevices = BootTicks.prepare(in: &devices, mappingInto: &memory, timer: timerGrant, writingTo: &console)
    #if EFI_KERNEL || GRAPHICS_DEMO
        let memoryMiB = UInt64(memory.pageCount) * PageGeometry.pageByteCount / (1024 * 1024)

        // EDK II disables the PL031 in the tree. Product boot needs the architectural timer alone.
        // Discover and quiesce inherited queues, without granting anyone access to the boot disk.
        var virtio = VirtioDiscovery.discover(in: &devices, mappingInto: &memory, writingTo: &console)
        let gpu: VirtioDomainDevice?
        if virtio.address(of: .gpu) != nil {
            gpu = VirtioDiscovery.take(.gpu, from: &virtio)
        } else {
            gpu = nil
        }

        let keyboard: VirtioDomainDevice?
        if virtio.address(of: .input) != nil {
            keyboard = VirtioDiscovery.take(.input, from: &virtio)
        } else {
            keyboard = nil
        }
    #else
        let clock = discoverDomainDevice(compatibleWith: Clock.deviceTreeName, in: &devices, mappingInto: &memory)
        var virtio = VirtioDiscovery.discover(in: &devices, mappingInto: &memory, writingTo: &console)
        let network = try? virtio.take(.network)
        let entropy = VirtioDiscovery.take(.entropy, from: &virtio)
        let block = VirtioDiscovery.take(.block, from: &virtio)
        let gpu = VirtioDiscovery.take(.gpu, from: &virtio)
    #endif

    // Every device is claimed, so the memory, mapper and all, moves into the heap's state for good.
    KernelHeap.start(with: memory)
    BootTicks.start(tickDevices)
    #if EFI_KERNEL || GRAPHICS_DEMO
        return DiscoveredMachine(console: console, memoryMiB: memoryMiB, keyboard: keyboard, gpu: gpu)
    #else
        return DiscoveredMachine(
            console: console, network: network, clock: clock, entropy: entropy, block: block, gpu: gpu)
    #endif
}

/// Ends a boot that got as far as it can: prints the pass marker and powers the machine off. The
/// kernel built with `-D SELFTEST_PANIC` panics here instead.
///
/// - Context: Thread. Never returns.
private func endBoot(writingTo console: consuming Console) -> Never {
    #if SELFTEST_PANIC
        panic(deliberatePanicReason)
    #else
        console.writeDiagnostic(bootPassMarker)
        console.write("\n")
        Machine.powerOff()
    #endif
}

/// The device tree the platform's loader left, checked; panics with what is wrong with it
/// otherwise. Read again by ``CoreStartup``, for the cores.
///
/// - Context: Early boot or thread.
func readDeviceTree() -> DeviceTree<DeviceTreeBlob> {
    do {
        return try DeviceTree(Machine.deviceTreeBlob())
    } catch {
        panic(error.reason)
    }
}

/// Has the firmware's later calls, the power-off among them, use the conduit `tree` names; panics
/// when the tree names none the kernel knows.
///
/// - Context: Early boot.
private func adoptFirmware(describedBy tree: DeviceTree<DeviceTreeBlob>) {
    do {
        try Machine.adoptFirmware(describedBy: tree)
    } catch {
        panic(error.reason)
    }
}

/// Adopts the machine's memory, which lends its address space to the drivers that map registers;
/// panics when the RAM the tree describes cannot hold the kernel.
///
/// - Context: Early boot.
private func adoptMemory(_ grant: consuming MemoryGrant, ram: Range<PhysicalAddress>?) -> KernelMemory {
    do {
        return try Machine.adoptMemory(grant, ram: ram)
    } catch {
        panic(error.reason)
    }
}

/// The console claimed from `devices` in place of `earlyConsole`; panics when the tree has no
/// console the kernel can drive.
///
/// - Context: Early boot.
private func discoverConsole(
    in devices: inout DeviceInventory<DeviceTreeBlob>,
    mappingInto memory: inout KernelMemory,
    replacing earlyConsole: consuming Console
) -> Console {
    do {
        return try Console(discoveredIn: &devices, mappingInto: &memory, replacing: earlyConsole)
    } catch {
        panic(error.reason)
    }
}

/// The device compatible with `name`, claimed from `devices` for the domain that drives it, its
/// registers mapped into `memory`; panics when the tree has no such device the kernel can hand out.
///
/// - Context: Early boot.
private func discoverDomainDevice(
    compatibleWith name: StaticString,
    in devices: inout DeviceInventory<DeviceTreeBlob>,
    mappingInto memory: inout KernelMemory
) -> DomainDevice {
    do {
        return try DomainDevice(discoveredIn: &devices, compatibleWith: name, mappingInto: &memory)
    } catch {
        panic(error.reason)
    }
}

/// Writes the memory line: the stretch of RAM the device tree describes, as two full-width
/// hexadecimal addresses, or that it describes none.
///
/// - Context: Early boot.
private func writeMemoryLine(_ memory: Range<PhysicalAddress>?, to console: inout Console) {
    console.writeDiagnostic(memoryLineStart)

    if let memory {
        console.write(hex: memory.lowerBound.rawValue)
        console.write("..<")
        console.write(hex: memory.upperBound.rawValue)
    } else {
        console.write(memoryNotDescribed)
    }

    console.write("\n")
}

/// Writes the page line: how many page frames the RAM holds, and how many of them are free.
///
/// - Context: Early boot.
private func writePageLine(of memory: borrowing KernelMemory, to console: inout Console) {
    console.writeDiagnostic(pageLineStart)
    console.write(decimal: UInt64(memory.pageCount))
    console.write(", free ")
    console.write(decimal: UInt64(memory.freePageCount))
    console.write("\n")
}
