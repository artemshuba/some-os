// AAPCS64 declarations for start.S. A machine word is 64 bits on the AArch64 ELF target.
unsigned long entry_level(void);
_Noreturn void enter_kernel(unsigned long entry);
_Noreturn void exit_stop(unsigned long reason);
