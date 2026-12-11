// The routines and data the `Arch` module's assembly files define, declared for Swift.
//
// Swift imports this header as the Clang module `ArchAssembly` (see `module.modulemap`). Only
// files in `Kernel/Arch/aarch64` import it; the rest of the kernel reaches the CPU through
// `Machine`. Each declaration's full contract is above its label in the assembly file named here.

#ifndef ARCH_ASSEMBLY_H
#define ARCH_ASSEMBLY_H

#include <stdint.h>

// Defined in Machine/cpu.S.

/// Returns CurrentEL[3:2], the current exception level (0...3). Reads no memory, uses no stack.
/// Clobbers x0.
uint64_t arch_current_el(void);

/// Executes HVC #0 with x0...x3 as given and returns x0. May clobber x0-x17.
uint64_t arch_hvc(uint64_t function, uint64_t arg1, uint64_t arg2, uint64_t arg3);

/// Masks D, A, I and F, then loops on WFI. Uses no stack. Never returns.
_Noreturn void arch_halt(void);

// Addresses the linker assigned, stored as data by Machine/cpu.S from the symbols of
// Boot/kernel.ld. Read only by Machine/MemoryMap.swift.

/// The image's first byte, `__kernel_start`.
extern const uint64_t arch_kernel_image_start;

/// One byte past the image's end, `__kernel_end`.
extern const uint64_t arch_kernel_image_end;

/// The boot stack's lowest byte, `__stack_bottom`.
extern const uint64_t arch_boot_stack_bottom;

/// One byte past the boot stack's highest byte, `__stack_top`: the initial stack pointer.
extern const uint64_t arch_boot_stack_top;

#endif
