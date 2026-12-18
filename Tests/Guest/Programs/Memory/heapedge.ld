/*
 * What heapedge.c, beside this file, adds to the layout of Runtime/ABI/box.ld: its `.edge` section,
 * after the zeroed data, on the second page before the next 2 MiB line, which is the most one level 3
 * translation table covers. So the program's last segment ends on the line's last page, where its
 * heap starts, and the heap needs a new table to grow past the line.
 */

/* What one level 3 table covers, and the page. */
HEAP_EDGE_TABLE_SPAN = 0x200000;
HEAP_EDGE_PAGE_SIZE = 4096;

SECTIONS
{
    .edge ALIGN(HEAP_EDGE_TABLE_SPAN) - 2 * HEAP_EDGE_PAGE_SIZE : {
        KEEP(*(.edge))
    }
}
INSERT AFTER .bss;
