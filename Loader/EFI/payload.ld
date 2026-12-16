/* A position-independent span of executable code and immutable literals for wrapper.S.
   Its first byte must be the EFI calling-convention thunk. check-payload.py checks the rest. */
ENTRY(efi_main)
SECTIONS {
    . = 0;
    .payload ALIGN(4096) : { KEEP(*(.text.efi_main)) *(.text*) *(.rodata*) }
    /DISCARD/ : { *(.swift_modhash*) *(.eh_frame*) *(.comment*) }
}
ASSERT(efi_main == ADDR(.payload), "entry must start the PE payload")
