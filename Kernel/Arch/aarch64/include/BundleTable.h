// The bundle's table: one row for each program the kernel image carries, at the offsets both
// `Box/bundle.S` and `Box/BundledProgram.swift` use.
//
// Plain integer macros, so the assembler reads them through the C preprocessor and Swift imports
// them as constants through `ArchAssembly.h`. Every offset is in bytes from the row's start; rows
// follow one another with no gap, 8-byte aligned.
//
//   0   the program's ID, the raw value of its `BundledProgram` case   8 bytes
//   8   the address of its first byte                                  8 bytes
//   16  its byte count                                                 8 bytes
//   24  the end

#ifndef BUNDLE_TABLE_H
#define BUNDLE_TABLE_H

#define BUNDLE_ROW_ID 0
#define BUNDLE_ROW_ADDRESS 8
#define BUNDLE_ROW_BYTE_COUNT 16
#define BUNDLE_ROW_SIZE 24

#endif
