// ARM64 PE entry. EL1, x0 image handle and x1 system table, firmware stack (AAPCS64).
// Keep page offsets intact for ADRP. Swift's efi_main preserves callee-saved registers.
.text
.p2align 12
.globl start
start:
.incbin "payload.bin"

// A relocatable entry pointer gives the firmware a base relocation for a non-preferred load.
.section .rdata,"dr"
.quad start
