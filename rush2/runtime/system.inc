// Numbers and records of the system layer that all processors share: what the library may rely on is written in docs/system.md.
// Errors have the numbers of macOS on every system

// Errors of the system that this code compares or makes
#define ENOENT 2
#define EINTR 4
#define EIO 5
#define E2BIG 7
#define EBADF 9
#define ECHILD 10
#define ENOMEM 12
#define EACCES 13
#define ENOTSOCK 38
#define EEXIST 17
#define EXDEV 18
#define ENOTDIR 20
#define EISDIR 21
#define EINVAL 22
#define ENOTTY 25
#define ERANGE 34
#define EAGAIN 35
#define EINPROGRESS 36
#define EALREADY 37
#define ENOTSUP 45
#define ECONNABORTED 53
#define EISCONN 56
#define ETIMEDOUT 60
#define ECONNREFUSED 61
#define ELOOP 62
#define ENAMETOOLONG 63
#define ECANCELED 89

// Our own
#define ERR_NO_HOST 1001                // the name of a machine that does not exist
#define ERR_LOOKUP 1002                 // names cannot be looked up now
#define ERR_LOCKED 1003                 // the rights cannot be changed any more
#define ERR_TRUST 1005                  // the certificate of the other side is not accepted
#define ERR_TLS 1006                    // another failure of a protected connection
#define ERR_KIND 1007                   // neither a file nor a directory
#define ERR_NAMES 1008                  // the file has several names, writing would change it at another place
#define ERR_SERVER 1009                 // the server that opens things for this process does not answer

#define FOREVER 0x7fffffffffffffff
#define PATH_AREA 1024                  // longest path of the system, its zero byte included
#define NAME_AREA 256                   // longest name in a directory: 255 bytes
#define CHUNK 0x40000000                // read and write take less than 2 GiB at once

// How a file is opened, bits; the library knows these numbers
#define OPEN_READ 1
#define OPEN_WRITE 2
#define OPEN_APPEND 4                   // every write goes to the end
#define OPEN_CREATE 8                   // made when it is missing
#define OPEN_NEW 16                     // must be missing
#define OPEN_CUT 32                     // what was in it goes away
#define OPEN_DIRECTORY 64
#define OPEN_LAST_LINK 128              // a link at the end of the path is an error, not followed
#define OPEN_NO_WAIT 256                // calls on it do not wait
#define OPEN_ANY_KIND 512               // also pipes, devices, sockets, files with several names

// What is told about a file: words of 64 bits
#define INFO_KIND 0                     // KIND_FILE...
#define INFO_SIZE 8
#define INFO_MODIFIED 16                // nanoseconds since 1970, at the limits of the type when it does not fit
#define INFO_ACCESSED 24
#define INFO_CHANGED 32
#define INFO_CREATED 40
#define INFO_ID 48                      // with INFO_DEVICE: which file it is, whatever its names are
#define INFO_DEVICE 56
#define INFO_LINKS 64
#define INFO_MODE 72                    // permission bits
#define INFO_USER 80
#define INFO_GROUP 88
#define INFO_ALLOCATED 96               // bytes on the disk
#define INFO_BYTES 104

#define FILE_OTHER 0
#define FILE_PLAIN 1
#define FILE_DIRECTORY 2
#define FILE_LINK 3
#define FILE_PIPE 4
#define FILE_SOCKET 5
#define FILE_DEVICE 6

// An address of the network: words of 64 bits
#define ADDR_FAMILY 0                   // 4 or 6
#define ADDR_PORT 8
#define ADDR_HOST 16                    // 16 bytes, of which IPv4 uses the first four
#define ADDR_SCOPE 32                   // number of the interface of a link-local address
#define ADDR_BYTES 40

// Entry of a directory for the library, words of 64 bits; the name follows, filled up to 8 bytes
#define ENTRY_KIND 0
#define ENTRY_SIZE 8
#define ENTRY_MODIFIED 16
#define ENTRY_ID 24
#define ENTRY_NAME_BYTES 32
#define ENTRY_HEAD 40
#define LIST_AREA_MIN 8192

// What rt_proc_start gets, words of 64 bits
#define START_PROGRAM 0                 // text: the path of the program, which begins with /
#define START_PROGRAM_BYTES 8
#define START_ARGS 16                   // texts (address, bytes) after the name of the program
#define START_ARGS_COUNT 24
#define START_ENV 32                    // texts NAME=value
#define START_ENV_COUNT 40              // -1 = the variables of this process
#define START_PLACE 48                  // open directory in which it starts, -1 = that of this process
#define START_IN 56                     // its descriptors 0, 1, 2: a descriptor of ours, or START_*
#define START_OUT 64
#define START_ERR 72
#define START_HOW 80                    // bit 0: a process group of its own, so that it ends with all it started

#define START_NOTHING -1                // reads as empty, what is written is lost
#define START_OURS -2                   // the one of this process with the same number
#define START_JOINED -3                 // of START_ERR: where the output goes

// What one waits for, bits
#define READY_READ 1
#define READY_WRITE 2
#define READY_END 4                     // the other side is gone, or an error
#define READY_ONCE 8                    // of a queue: tell it once
#define READY_SURE 64                   // of rt__wait_fd: also when the task was asked to end

// An event for the library, words of 64 bits
#define HAPPENED_TOKEN 0
#define HAPPENED_WHAT 8                 // READY_*, READY_WAKE, READY_SIGNAL
#define HAPPENED_COUNT 16               // bytes that wait, connections of a listener, number of signals
#define HAPPENED_WHO 24                 // the descriptor or the signal
#define HAPPENED_BYTES 32
#define QUEUE_MOST 64                   // events of one call
#define READY_WAKE 16
#define READY_SIGNAL 32
