// The routines and data the `Arch` module's assembly files define, declared for Swift.
//
// Swift imports this header as the Clang module `ArchAssembly` (see `module.modulemap`). Only
// files in `Kernel/Arch/aarch64` import it; the rest of the kernel reaches the CPU through
// `Machine`. Each declaration's full contract is above its label in the assembly file named here.

#ifndef ARCH_ASSEMBLY_H
#define ARCH_ASSEMBLY_H

#include <stdint.h>

#include "BoxFrame.h"
#include "BundleTable.h"

// Defined in Machine/cpu.S.

/// Returns CurrentEL[3:2], the current exception level (0...3). Reads no memory, uses no stack.
/// Clobbers x0.
uint64_t arch_current_el(void);

/// Returns FPCR, the floating-point control register. Reads no memory, uses no stack.
uint64_t arch_read_floating_point_control(void);

/// Returns FPSR, the floating-point status register. Reads no memory, uses no stack.
uint64_t arch_read_floating_point_status(void);

/// Returns TPIDR_EL0, the thread word EL0 can write. Reads no memory, uses no stack.
uint64_t arch_read_thread_word(void);

/// Executes HVC #0 with x0...x3 as given and returns x0. May clobber x0-x17.
uint64_t arch_hvc(uint64_t function, uint64_t arg1, uint64_t arg2, uint64_t arg3);

/// Executes SMC #0 with x0...x3 as given and returns x0. May clobber x0-x17.
uint64_t arch_smc(uint64_t function, uint64_t arg1, uint64_t arg2, uint64_t arg3);

/// Masks D, A, I and F, then loops on WFI. Uses no stack. Never returns.
_Noreturn void arch_halt(void);

/// Returns DAIF.I as zero or one, without changing it.
uint64_t arch_irqs_masked(void);

/// Masks D, A, I and F. Uses no stack.
void arch_mask_interrupts(void);

/// Unmasks I, so the CPU takes IRQs; D, A and F stay as they are. Uses no stack.
void arch_unmask_interrupts(void);

/// Executes WFI: returns once an interrupt is pending, masked or not, or earlier. Uses no stack.
void arch_wait_for_interrupt(void);

/// Executes YIELD: hints that the caller waits in a spin loop. Uses no stack.
void arch_pause_while_spinning(void);

/// Returns CNTFRQ_EL0: the system counter's frequency in Hz in bits 31:0. Bits 63:32 are RES0.
uint64_t arch_counter_frequency(void);

/// Returns CNTVCT_EL0, the virtual count, read after every earlier instruction (ISB first).
uint64_t arch_virtual_count(void);

/// Returns CNTV_CVAL_EL0, the calling core's EL1 virtual timer's deadline. Reads no memory.
uint64_t arch_virtual_timer_deadline(void);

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

/// Stores to `arch_selftest_store_target`, a word of code, to test a write to read-only memory.
void arch_selftest_store(void);

/// Branches to `arch_selftest_data_target`, an instruction in `.data`, to test executing data.
void arch_selftest_execute(void);

/// Moves SP to the boot stack's bottom and pushes, to test the guard page below the stack.
void arch_selftest_overflow(void);

/// The word of code `arch_selftest_store` writes. Declared only for its address.
extern const uint64_t arch_selftest_store_target;

/// The instruction in `.data` `arch_selftest_execute` branches to. Declared only for its address.
extern const uint32_t arch_selftest_data_target;

/// Returns SCTLR_EL1: whether translation, the caches and WXN are on.
uint64_t arch_system_control(void);

/// Returns TCR_EL1: the shape of the translation regime.
uint64_t arch_translation_control(void);

/// Returns TTBR0_EL1, whose address bits name the lower half's level 0 table.
uint64_t arch_translation_table_base(void);

/// Returns the address of the kernel's level 0 table, the first page of the boot tables.
uint64_t arch_kernel_translation_table(void);

/// Makes earlier table writes visible to the table walker and to later instructions: DSB ISH, ISB.
void arch_synchronize_tables(void);

/// Returns MPIDR_EL1, which names the calling core. Reads no memory, uses no stack.
uint64_t arch_core_identity(void);

/// Returns the address of `arch_core_start`, where a core the firmware starts begins.
uint64_t arch_core_start_address(void);

/// DSB ISH: every earlier memory access completes for every core before the next instruction.
void arch_complete_memory_accesses(void);

/// Writes TTBR0_EL1, a level 0 table and an address space identifier, then an ISB.
void arch_set_translation_table_base(uint64_t value);

/// Removes every TLB entry tagged with address space identifier `identifier`: TLBI ASIDE1IS between
/// DSBs, then an ISB.
void arch_forget_address_space(uint64_t identifier);

/// Cleans the data cache lines of `count` bytes from `start` and invalidates the instruction cache,
/// so instructions written there as data can be fetched.
void arch_synchronize_instruction_fetch(uint64_t start, uint64_t count);

// Defined in Exceptions/BoxEntry.S, with the frame layout of BoxFrame.h.

/// Runs a box at EL0 from the registers in the frame at address `frame` with `table_base` in
/// TTBR0_EL1, until the box takes an exception; returns BOX_STOPPED_SYNCHRONOUS or
/// BOX_STOPPED_INTERRUPT, with the box's registers back in the frame. Thread context.
uint64_t arch_run_box(uint64_t frame, uint64_t table_base);

// Defined in Box/bundle.S.

/// How many rows the bundle's table has: one for each program the image carries.
uint64_t arch_bundle_program_count(void);

/// The program ID in row `row` of the bundle's table, below arch_bundle_program_count.
uint64_t arch_bundle_program_id(uint64_t row);

/// The address of the program in row `row` of the bundle's table.
uint64_t arch_bundle_program_start(uint64_t row);

/// The byte count of the program in row `row` of the bundle's table.
uint64_t arch_bundle_program_size(uint64_t row);

// Defined in Threads/context.S. A context word is the 64-bit word that holds a resting thread's
// stack pointer; these take and give its address as a number.

/// Pushes x19-x30, d8-d15 and TPIDR_EL1 on the running stack, stores SP in the word at `save`,
/// loads SP from the word at `load`, pops the same registers from there and returns into the thread
/// they belong to. Thread context, interrupts unmasked.
void arch_switch_context(uint64_t save, uint64_t load);

/// Writes a zeroed thread-local block at the top of the stack that ends at `stack_top`, a context
/// word below it, and below that a switch frame that, when switched to, sets TPIDR_EL1 to the block
/// and calls `entry`, which must never return. Returns the word's address.
uint64_t arch_make_context(uint64_t stack_top, void (*entry)(void));

/// Returns the address of the boot thread's context word, in the zeroed data. Uses no stack.
uint64_t arch_boot_context_word(void);

// Defined in Threads/abandon.S.

/// Calls `entry(argument)` with the running thread's depth at 0 and a resume point saved, on the
/// stack whose top is `stack_top`, through SP_EL0; returns 0 when `entry` returns, or 1 when
/// `arch_abandon` abandoned it. Thread context, on SP_EL1.
uint64_t arch_run_abandonable(void (*entry)(void *), void *argument, uint64_t stack_top);

/// Discards the running code back to the thread's resume point and returns 1 from its
/// `arch_run_abandonable`; ends the fault being reported, if any. Thread or fault context.
_Noreturn void arch_abandon(void);

/// Returns the running thread's kernel word `index`: 0 the resume frame, 1 the depth, 3 the
/// portable kernel's number. Words 2 and 4, pointers, have accessors of their own. Any context; uses no stack.
uint64_t arch_thread_word(uint64_t index);

/// Sets the running thread's kernel word `index` to `value`. Any context; uses no stack.
void arch_set_thread_word(uint64_t index, uint64_t value);

/// Returns the running thread's word 2, the portable kernel's pointer. Any context; uses no stack.
void *arch_thread_heap(void);

/// Sets the running thread's word 2 to `heap`. Any context; uses no stack.
void arch_set_thread_heap(void *heap);

/// Returns the running thread's word 4, the portable kernel's record pointer. Any context; uses no
/// stack.
void *arch_thread_record(void);

/// Sets the running thread's word 4 to `record`. Any context; uses no stack.
void arch_set_thread_record(void *record);

// Defined in Threads/register-check.S.

/// Fills x19-x28 and d8-d15 with values that depend on SP, calls `call`, and returns how many of
/// them came back changed. Thread context.
uint64_t arch_check_callee_saved(void (*call)(void));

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

/* EFI handoff v2, from the start of the tree window. */
extern const uint64_t arch_efi_header_offset;

/// Image reservation in bytes, shared with the EFI note and loader.
extern const uint64_t arch_image_slot_size;

/// The image's first byte, `__kernel_start`.
extern const uint64_t arch_kernel_image_start;

/// One byte past the image's end, `__kernel_end`.
extern const uint64_t arch_kernel_image_end;

/// The boot stack's lowest byte, `__stack_bottom`.
extern const uint64_t arch_boot_stack_bottom;

/// One byte past the boot stack's highest byte, `__stack_top`: the initial stack pointer.
extern const uint64_t arch_boot_stack_top;

/// The first byte of code, `__text_start`, and one past its last page, `__text_end`.
extern const uint64_t arch_code_start;
extern const uint64_t arch_code_end;

/// The first byte of read-only data, `__rodata_start`, and one past its last page, `__rodata_end`.
extern const uint64_t arch_constants_start;
extern const uint64_t arch_constants_end;

/// The first byte of writable data, `__data_start`, and one past the boot tables, `__data_end`.
extern const uint64_t arch_data_start;
extern const uint64_t arch_data_end;

/// The fault stacks, one for each core: the first one's guard, `__fault_stacks_start`, the
/// distance from one core's guard to the next, `__fault_stack_stride`, and a stack's size,
/// `__fault_stack_size`. Core n's stack ends n + 1 strides past the start and begins its size below
/// that.
extern const uint64_t arch_fault_stacks_start;
extern const uint64_t arch_fault_stack_stride;
extern const uint64_t arch_fault_stack_size;

/// The pool of boot table pages: `__boot_tables_start` to `__boot_tables_end`.
extern const uint64_t arch_boot_tables_start;
extern const uint64_t arch_boot_tables_end;

/// How many of the pool's pages `_start` filled; the rest are free for `BootTablePool`.
extern const uint64_t arch_boot_tables_used_by_stub;

// Two words of the zeroed data, defined in Machine/cpu.S and placed first and last in `.bss` by
// Boot/kernel.ld. Nothing writes them. Read only by Machine/Machine.swift.

/// The first word of `.bss`.
extern const uint64_t arch_zeroed_data_first_probe;

/// The last word of `.bss`.
extern const uint64_t arch_zeroed_data_last_probe;

#endif
