// The box frame: a box's registers while it is not running, at the offsets both
// `Exceptions/BoxEntry.S` and `Box/BoxRegisters.swift` use.
//
// Plain integer macros, so the assembler reads them through the C preprocessor and Swift imports
// them as constants through `ArchAssembly.h`: one list, no copy to keep in step. Every offset is in
// bytes from the frame's start; the frame itself is 16-byte aligned.
//
//   0    x0 ... x30                       248 bytes
//   248  SP_EL0, the box's stack pointer    8 bytes
//   256  ELR_EL1, the box's next pc         8 bytes
//   264  SPSR_EL1, the box's PSTATE         8 bytes
//   272  FPCR, FPSR                        16 bytes
//   288  ESR_EL1, FAR_EL1                  16 bytes, written when the box stops, never read back
//   304  TPIDR_EL0, the box's thread word   8 bytes, then 8 bytes unused
//   320  q0 ... q31                       512 bytes
//   832  the end

#ifndef BOX_FRAME_H
#define BOX_FRAME_H

#define BOX_FRAME_GENERAL 0
#define BOX_FRAME_STACK_POINTER 248
#define BOX_FRAME_PROGRAM_COUNTER 256
#define BOX_FRAME_PROCESSOR_STATE 264
#define BOX_FRAME_FLOATING_POINT_CONTROL 272
#define BOX_FRAME_FLOATING_POINT_STATUS 280
#define BOX_FRAME_SYNDROME 288
#define BOX_FRAME_FAULT_ADDRESS 296
#define BOX_FRAME_THREAD_WORD 304
#define BOX_FRAME_VECTORS 320
#define BOX_FRAME_SIZE 832

// Why `arch_run_box` returned: what the box did that took the CPU back.
#define BOX_STOPPED_SYNCHRONOUS 0
#define BOX_STOPPED_INTERRUPT 1

#endif
