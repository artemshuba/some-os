/* The console's buffer, shared by console.c and system.c. */

#ifndef SWIFTOS_CONSOLE_H
#define SWIFTOS_CONSOLE_H

/* Writes what the standard streams hold and have not written; returns 0, or EOF when the kernel
 * refused it. */
int console_flush(void);

#endif
