/* Independent EL1 fixture. The board and slot come from the production linker scripts. */
INCLUDE layout.ld
ENTRY(_start)
PHDRS {
    code PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
    zero PT_LOAD FLAGS(6);
    contract PT_NOTE FLAGS(4);
}
SECTIONS {
    /* First instruction at the kernel's physical entry. */
    . = KERNEL_BASE;
    .text : { *(.text*) } :code
    CODE_END = ADDR(.text) + SIZEOF(.text);
    /* Two RW loads share one page, with eight bytes of padding between them. */
    .data ALIGN(PAGE_SIZE) : { *(.data*) } :data
    .bss ALIGN(16) (NOLOAD) : { *(.bss*) } :zero
    /* Only the file contains the handoff contract. */
    .note.someOS 0 (INFO) : { *(.note.someOS) } :contract
    /DISCARD/ : { *(.comment*) }
}
ASSERT(_start == KERNEL_BASE, "unexpected entry")
ASSERT(zeroes == pattern + 16, "fixture must have a gap")
ASSERT(ADDR(.bss) + SIZEOF(.bss) <= KERNEL_BASE + IMAGE_SLOT_SIZE, "fixture exceeds slot")
