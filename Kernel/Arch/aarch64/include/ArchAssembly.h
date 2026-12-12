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

/// Executes SMC #0 with x0...x3 as given and returns x0. May clobber x0-x17.
uint64_t arch_smc(uint64_t function, uint64_t arg1, uint64_t arg2, uint64_t arg3);

/// Masks D, A, I and F, then loops on WFI. Uses no stack. Never returns.
_Noreturn void arch_halt(void);

/// Masks D, A, I and F. Uses no stack.
void arch_mask_interrupts(void);

/// Unmasks I, so the CPU takes IRQs; D, A and F stay as they are. Uses no stack.
void arch_unmask_interrupts(void);

/// Executes WFI: returns once an interrupt is pending, masked or not, or earlier. Uses no stack.
void arch_wait_for_interrupt(void);

/// Returns CNTFRQ_EL0: the system counter's frequency in Hz in bits 31:0. Bits 63:32 are RES0.
uint64_t arch_counter_frequency(void);

/// Returns CNTVCT_EL0, the virtual count.
uint64_t arch_virtual_count(void);

/// Writes CNTV_CVAL_EL0, the EL1 virtual timer's deadline, then synchronizes with ISB.
void arch_set_virtual_timer_deadline(uint64_t count);

/// Writes CNTV_CTL_EL0, the EL1 virtual timer's control, then synchronizes with ISB.
void arch_set_virtual_timer_control(uint64_t value);

/// Returns ESR_EL1: why the last synchronous exception or SError taken to EL1 was taken.
uint64_t arch_fault_syndrome(void);

/// Returns FAR_EL1: the address of the last faulting access, when the syndrome says it is valid.
uint64_t arch_fault_address(void);

/// Returns ELR_EL1: the address the last exception taken to EL1 would return to.
uint64_t arch_fault_return_address(void);

/// Sets SP to the aligned, unmapped `address` and loads a byte there to test the fault stack.
uint8_t arch_selftest_fault(uint64_t address);

// Defined in Runtime/CompilerRuntime.S: `memset`, `memcpy` and `memmove` under second names. The
// compiler knows the standard names and may fold or replace a call to them; a call to these is
// made as written. Called only by Machine/CompilerRuntimeCheck.swift.

/// `memset`: fills `count` bytes at `destination` with the low byte of `value`.
void *arch_runtime_fill(void *destination, int value, unsigned long count);

/// `memcpy`: copies `count` bytes from `source` to `destination`, which must not overlap.
void *arch_runtime_copy(void *destination, const void *source, unsigned long count);

/// `memmove`: copies `count` bytes from `source` to `destination`, which may overlap.
void *arch_runtime_move(void *destination, const void *source, unsigned long count);

// Addresses the linker assigned, stored as data by Machine/cpu.S from the symbols of
// Boot/kernel.ld. Read only by Machine/MemoryMap.swift.

/// The first byte of the memory the loader leaves the device tree blob in, `__device_tree_start`.
extern const uint64_t arch_device_tree_start;

/// One byte past that memory, `__device_tree_end`.
extern const uint64_t arch_device_tree_end;

/// The image's first byte, `__kernel_start`.
extern const uint64_t arch_kernel_image_start;

/// One byte past the image's end, `__kernel_end`.
extern const uint64_t arch_kernel_image_end;

/// The boot stack's lowest byte, `__stack_bottom`.
extern const uint64_t arch_boot_stack_bottom;

/// One byte past the boot stack's highest byte, `__stack_top`: the initial stack pointer.
extern const uint64_t arch_boot_stack_top;

// Two words of the zeroed data, defined in Machine/cpu.S and placed first and last in `.bss` by
// Boot/kernel.ld. Nothing writes them. Read only by Machine/Machine.swift.

/// The first word of `.bss`.
extern const uint64_t arch_zeroed_data_first_probe;

/// The last word of `.bss`.
extern const uint64_t arch_zeroed_data_last_probe;

#endif
