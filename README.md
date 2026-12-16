# someOS

someOS is an experimental operating system for AArch64, written in Embedded Swift.
It runs on QEMU's `virt` machine. The kernel schedules Swift tasks across multiple
cores and runs device drivers as supervised services.

The project explores how much isolation Swift can provide within a shared address
space. Native services communicate over typed channels and transfer capabilities
by moving values. Programs that need hardware isolation run at EL0 with separate
page tables. Both use the same model of resource ownership.

## Run someOS

The tested development environment is macOS on Apple silicon. The build uses
the Swift 6.4.3 release toolchain, Xcode's SDK, QEMU 11.1.4, CMake and Python 3.
Follow the [toolchain guide](docs/TOOLCHAIN.md) to prepare the Swift and picolibc
source archives in `artifacts/downloads/`. The build checks their hashes locally.

From the repository root, start an interactive serial console.

```sh
make tools
make run-uefi
```

After the boot diagnostics, try `version` or `help` at the `someOS>` prompt.
Type `shutdown` to power off. For [VirtIO keyboard input](docs/ARCHITECTURE.md#keyboard-input),
use `make run-keyboard`. Focus the QEMU window and type there. The prompt, echo and
command output remain in the launching terminal. The current layout is US ASCII.

## Boot profiles

`make run` boots the demonstrations directly. The serial log follows initialization, driver
startup, interprocess communication and storage operations. The guest powers
off when the demonstrations finish. The next direct boot reuses `build/disk.img`.
`make run-fresh` replaces that disk and discards its contents.

For the firmware boot path, `make run-uefi` uses a disposable GPT disk and a
fresh EDK II variable store. `make image` writes a standalone disk to
`build/uefi/someOS.img` and refuses to overwrite an existing image. See
[UEFI disk boot](docs/ARCHITECTURE.md#uefi-disk-boot) for the current payload
and the loader's contract with the kernel.

## Check a change

| Command | Coverage |
| --- | --- |
| `make test-quick` | Host tests, storage images, direct boot and persistence across reboots |
| `make test` | Full direct-boot suite, including fault handling and recovery |
| `make test-uefi-kernel` | Persistent kernel, firmware memory map, serial console and VirtIO keyboard |
| `make test-uefi` | Disk layout, loader and firmware handoff |
| `make lint` | Swift formatting, source rules and boot diagnostics |
| `make help` | All build, run and test targets |

## Explore the system

- [Architecture](docs/ARCHITECTURE.md) traces the implementation and maps features to source files.
- [Vision](docs/VISION.md) describes the longer-term design.
- [Invariants](docs/INVARIANTS.md) lists the guarantees each change must preserve.
- [Testing](docs/TESTING.md) explains what each test establishes and how to reproduce failures.
- [Project guide](READ_FIRST_PROJECT_CONTEXT.md) covers the development workflow and milestones.
