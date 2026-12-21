# someOS

someOS is an experimental operating system for AArch64, written in Embedded Swift.
It runs on QEMU's `virt` machine. The kernel schedules Swift tasks across multiple
cores and runs device drivers as supervised services.

![someOS desktop in QEMU with Terminal showing the output of about alongside the System window](docs/images/desktop.png)

Run the [desktop prototype](docs/architecture/Graphics.md#desktop) with
`make run-desktop`. Type `about` in Terminal to see the system information shown above.

The project explores how much isolation Swift can provide within a shared address
space. Native services communicate over typed channels and transfer capabilities
by moving values. Programs that need hardware isolation run at EL0 with separate
page tables. Both use the same model of resource ownership.

## Development

someOS is a personal research project. I use AI coding agents to explore
designs, implement features, write tests and review changes. One question
behind the project is how to check the code these agents produce.

For example, [the display test](docs/TESTING.md#the-steps-of-make-test)
deliberately crashes the display driver after 40 frames. The kernel resets
the device before releasing its buffers, and a supervisor starts a new driver.
The test captures the QEMU screen and checks that frame 120 reached the display.
I also use [deliberate breakages](docs/TESTING.md#regression-checks-with-deliberate-breakages)
to check whether the tests catch specific mistakes.

The project targets QEMU's AArch64 `virt` machine. Physical hardware and
long-running workloads remain unverified. The interactive shell runs three bundled applications,
`version`, `greet` and `count`, alone or joined by bars, each in a hardware domain of its own. The storage and driver recovery demonstrations run in a separate
[boot profile](#boot-profiles).

## Run someOS

The tested development environment is macOS on Apple silicon. The build uses
the Swift 6.4.3 release toolchain, Xcode's SDK, QEMU 11.1.4, CMake and Python 3.
Follow the [toolchain guide](docs/TOOLCHAIN.md) to prepare the Swift and picolibc
source archives in `artifacts/downloads/`. The build checks their hashes locally.

From the repository root, start the desktop in QEMU.

```sh
make tools
make run-desktop
```

Drag a title bar to move a window or its lower right corner to resize it.
Type `version` in Terminal to run the [first Swift application](#first-swift-application).
Close both windows or type `shutdown` to power off. The prototype shuts down
automatically after five minutes.

### Graphical terminal

Use `make run-keyboard` to boot directly into the graphical terminal through UEFI.

![someOS boot screen in QEMU with the Swift logo, system information and command prompt](docs/images/boot.png)

Focus the QEMU window. The boot screen shows a text logo alongside the system
version, CPU count, memory and device information. At the `someOS>` prompt,
type `about` to print the summary again, `version` for the short banner,
`greet` to be asked for your name, `help` for the command list or `shutdown` to
power off. Ctrl+C stops a program and Ctrl+D ends its input. The [VirtIO keyboard](docs/architecture/Drivers.md#keyboard-input)
uses the US ASCII layout. The launching terminal shows detailed boot diagnostics
and an ASCII version of the session over serial.

The [graphical terminal](docs/architecture/Display.md#graphical-terminal) starts at
1280×720. Use `make run-keyboard RESOLUTION=1920x1080` to select another boot resolution.
Resizing the window scales the picture. Use `make run-uefi` for a headless session.

## First Swift application

Type `version` at the prompt. The shell starts a fresh copy of
[version.swift](Commands/Version/Version.swift) in its own address space at EL0.
It is ordinary Swift, with `@main` and the standard library's `print`, and it asks
`ProcessInfo` for the system's name and version.
[statistics.swift](Tests/Guest/Programs/Runtime/statistics.swift) shows an array and an interpolated string.
The program receives one capability for its output and one for diagnostics. When it exits, the
shell displays the next prompt.

[greet](Commands/Greet/Greet.swift) takes a name from its command line or asks for one:

```text
someOS> greet "Ada Lovelace"
Hello, Ada Lovelace!
someOS> greet
What is your name?
Ada
Hello, Ada!
```

[count](Commands/Count/Count.swift) says how many lines you typed before Ctrl+D, or how many another
command wrote. A bar joins the output of one command to the input of the next, up to four commands:

```text
someOS> version | count
1
someOS> greet Ada | greet
What is your name?
Hello, Hello, Ada!!
```

A bar between quotes is part of a word: `greet "a|b"` greets `a|b`, and `greet a|b` asks for a command `b`.

The other three commands are built into the shell. [Adding a command](docs/ARCHITECTURE.md#adding-a-command)
takes a Swift file, its declarations and a launch permission.

Run `make build/programs/version.elf` to build the executable on its own.
The boot image carries this [application](docs/architecture/Domains.md#foreground-applications)
in the kernel's read-only program bundle.

## Boot profiles

`make run` boots the demonstrations directly. The serial log follows initialization, driver
startup, interprocess communication and storage operations. The guest powers
off when the demonstrations finish. The next direct boot reuses `build/disk.img`.
`make run-fresh` replaces that disk and discards its contents.

Use `make run-graphics` for the [software graphics sample sheet](docs/architecture/Graphics.md).
It shows shapes, gradients, clipping and bitmap text on a 640×480 VirtIO display
for thirty seconds. It uses a null disk and leaves the persistent image alone.

For the firmware boot path, `make run-uefi` uses a disposable GPT disk and a
fresh EDK II variable store. `make image` writes a standalone disk to
`build/uefi/someOS.img` and refuses to overwrite an existing image. See
[UEFI disk boot](docs/architecture/Boot.md#uefi-disk-boot) for the current payload
and the loader's contract with the kernel.

## Check a change

| Command | Coverage |
| --- | --- |
| `make test-plan` | Preview [checks for changed files](docs/TESTING.md#selecting-checks-during-development) and the expected QEMU boot count |
| `make test-affected PHASE=dev` | Run development checks for the changed areas |
| `make test-affected` | Run the branch checks before merge, including lint and relevant breakages |
| `make test-affected PHASE=integration BASE=<previous-main-sha>` | Check the integrated tree after branch acceptance |
| `make test-quick` | Host tests, storage images, direct boot and persistence across reboots |
| `make test` | Full direct-boot suite, including fault handling and recovery |
| `make test-graphics` | Compare the QEMU sample sheet with an independent renderer and check four refusal paths |
| `make test-terminal` | Screenshots, console interaction and serial fallback |
| `make test-session` | EFI startup failures, serial fallback and resource return after shutdown |
| `make test-data-disk` | A second disk beside the boot disk: recognized, opened and never confused with it |
| `make test-uefi-kernel` | Firmware memory map, persistent kernel, serial commands, keyboard and terminal |
| `make test-uefi` | Disk layout, loader and firmware handoff |
| `make lint` | Swift formatting, source rules and boot diagnostics |
| `make help` | All build, run and test targets |

For parallel work, see [shared integration](docs/TESTING.md#shared-integration)
for how to check several changes together before merging.

## Explore the system

- [Architecture](docs/ARCHITECTURE.md) traces the implementation and maps features to source files.
- [GitHub Issues](https://github.com/artemshuba/some-os/issues) is open for community bug reports and feature requests.
- [Invariants](docs/INVARIANTS.md) lists the guarantees each change must preserve.
- [Testing](docs/TESTING.md) explains what each test establishes and how to reproduce failures.
- [Project guide](READ_FIRST_PROJECT_CONTEXT.md) covers the development workflow and milestones.

## License

someOS is licensed under the [Apache License 2.0](LICENSE).

The [Swift bird artwork](Fonts/README.md) is adapted from Swift-DocC-Render
and carries its [license and runtime library exception](Fonts/SwiftDocC-Render/LICENSE.txt)
and [copyright notice](Fonts/SwiftDocC-Render/NOTICE.txt).
The [Terminus font data](Fonts/Terminus/) is licensed under the
[SIL Open Font License 1.1](Fonts/Terminus/OFL.txt).
