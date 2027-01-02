// Shared by the files of the system layer for Windows: windows_files.S, windows_door.S, windows_wait.S, windows_proc.S, sys.S.
// What the library may rely on is written in docs/system.md, what is different here in docs/windows.md.
//
// Rules of these files, besides those of rt.inc:
//   - a text is an address and a number of bytes; a zero byte inside is EINVAL
//   - a result is zero or positive, or minus the number of an error (system.inc). An error of Windows without such a number is
//     its own + 500
//   - a descriptor is 0, 1, 2 or a handle of Windows: handles are multiples of 4, so they never look like the first three.
//     Queues (windows_wait.S) are addresses with the bit QUEUE_BIT
//   - no handle is inherited by other programs
//   - a path is written with `/`, or `\` where a person wrote it so; what the system reports always has `/`: C:/dir/file.
//     Files are opened by NtCreateFile, which has no limit of 260 characters and opens names in an open directory
//   - what outlives a call and belongs to no region comes from rt__heap_take
#include "rt.inc"
#include "../system.inc"

#define EPERM 1
#define ESPIPE 29
#define ENOTEMPTY 66
#define ENOTCAPABLE 107
#define EILSEQ 92

#define QUEUE_BIT 62
#define SOCKET_BIT 61                  // Winsock handles must use closesocket
#define WIDE_UNITS (PATH_AREA + 40)     // of a path in UTF-16, with a prefix of the system
#define WIDE_BYTES (2 * WIDE_UNITS)

// Rights to a file
#define FILE_DATA_READ 0x1
#define FILE_DATA_WRITE 0x2
#define FILE_TRAVERSE 0x20
#define FILE_LOOK 0x80                  // FILE_READ_ATTRIBUTES
#define FILE_SET 0x100                  // FILE_WRITE_ATTRIBUTES
#define FILE_DELETE 0x10000
#define FILE_SYNCHRONIZE 0x100000
#define FILE_READS 0x120089
#define FILE_WRITES 0x120196

// How NtCreateFile opens
#define NEW_OPEN 1
#define NEW_CREATE 2
#define NEW_OPEN_IF 3
#define FOR_DIRECTORY 0x1
#define FOR_WAITING 0x20                // calls wait, the file has a place
#define FOR_FILE 0x40
#define FOR_BACKUP 0x4000
#define FOR_LINK 0x200000               // the link itself

#define ATTRIBUTE_READ_ONLY 0x1
#define ATTRIBUTE_DIRECTORY 0x10
#define ATTRIBUTE_LINK 0x400            // a reparse point

// Result of a routine that did not succeed
.macro FAIL number
    mov rax, -(\number)
.endm
