// What differs between the systems. The runtime is one source for macOS and for Linux, both on ARM64. Its files are
// written with the names of macOS; what another system calls differently, or counts differently, stands here. What
// a system does in a way of its own stands in the files of that system, which are empty for the other one:
//
//   macos.S  linux.S            sleeping, memory, threads, clocks, facts about the machine
//   macos_sys.S  linux_sys.S    files, queues of events, programs: the part below sys.S, sysnet.S, sysproc.S, door.S
//
// Numbers of errors are those of macOS everywhere: they are what the library knows (std/sys.rush). linux.S
// translates them, on the way in and on the way out.

// ---- names of the C library ----------------------------------------------------------------------------------------
// macOS puts an underscore in front of every C name, Linux does not. Names of the runtime keep theirs: there
// _rt_x is a second, hidden name of rt_x
#ifdef __ELF__
#define __exit _Exit
#define _abort abort
#define _accept accept
#define _access access
#define _atoi atoi
#define _bind bind
#define _bzero bzero
#define _calloc calloc
#define _cfmakeraw cfmakeraw
#define _close close
#define _connect connect
#define _dlopen dlopen                  // and the next one: for cuda.S. glibc has them in libc.so.6 since 2.34, before in libdl.so.2
#define _dlsym dlsym
#define _exit exit
#define _fchmod fchmod
#define _fcntl fcntl
#define _free free
#define _freeaddrinfo freeaddrinfo
#define _fsync fsync
#define _ftruncate ftruncate
#define _getaddrinfo getaddrinfo
#define _getenv getenv
#define _getpagesize getpagesize
#define _getpeername getpeername
#define _getpid getpid
#define _getrlimit getrlimit
#define _getsockname getsockname
#define _getsockopt getsockopt
#define _ioctl ioctl
#define _isatty isatty
#define _kill kill
#define _listen listen
#define _lseek lseek
#define _madvise madvise
#define _malloc malloc
#define _memcpy memcpy
#define _memmove memmove
#define _memset memset
#define _mkdirat mkdirat
#define _mkdtemp mkdtemp
#define _mmap mmap
#define _mprotect mprotect
#define _munmap munmap
#define _open open
#define _openat openat
#define _pipe pipe
#define _poll poll
#define _pread pread
#define _pthread_attr_destroy pthread_attr_destroy
#define _pthread_attr_init pthread_attr_init
#define _pthread_attr_setdetachstate pthread_attr_setdetachstate
#define _pthread_attr_setguardsize pthread_attr_setguardsize
#define _pthread_attr_setstacksize pthread_attr_setstacksize
#define _pthread_create pthread_create
#define _pthread_key_create pthread_key_create
#define _pthread_once pthread_once
#define _pthread_setspecific pthread_setspecific
#define _pthread_sigmask pthread_sigmask
#define _pwrite pwrite
#define _read read
#define _readlink readlink
#define _readlinkat readlinkat
#define _recvfrom recvfrom
#define _recvmsg recvmsg
#define _sched_yield sched_yield
#define _sendto sendto
#define _setrlimit setrlimit
#define _setsockopt setsockopt
#define _shutdown shutdown
#define _sigaction sigaction
#define _sigaltstack sigaltstack
#define _signal signal
#define _snprintf snprintf
#define _socket socket
#define _strcmp strcmp
#define _strdup strdup
#define _strlen strlen
#define _strstr strstr
#define _tcgetattr tcgetattr
#define _tcsetattr tcsetattr
#define _unlinkat unlinkat
#define _usleep usleep
#define _waitid waitid
#define _waitpid waitpid
#define _write write
#define _writev writev
// What only macOS has: linux.S does the same under these names
#define __NSGetEnviron _rt__environ
#define _atexit _rt__atexit
#define _clock_gettime_nsec_np _rt__clock
#define _getentropy _rt__entropy
#define _memset_s _rt__wipe
#define _os_sync_wake_by_address_all _rt__wake_all
#define _os_sync_wake_by_address_any _rt__wake_one
#define _os_unfair_lock_lock _rt__lock_take
#define _os_unfair_lock_unlock _rt__lock_give
#define _pthread_atfork _rt__atfork
#endif

// ---- numbers of the runtime ------------------------------------------------------------------------------------------
#ifdef __ELF__
#define PAGE_BYTES 65536                // the largest page a kernel for this processor may have
#define ADDRESS_BITS 48                 // of programs
#define ERRNO_OWN 500                   // added to the number of an error that macOS does not have

#define ONCE_NEW 0                      // PTHREAD_ONCE_INIT
#define DETACHED 1                      // PTHREAD_CREATE_DETACHED
#define CLOCK_WALL 0                    // CLOCK_REALTIME
#define CLOCK_STEADY 1                  // CLOCK_MONOTONIC
#define CLOCK_PROCESS_CPU 2
#define CLOCK_THREAD_CPU 3

#define ALTSTACK_LOW 0                  // stack_t
#define ALTSTACK_FLAGS 8
#define ALTSTACK_BYTES 16
#define ALTSTACK_OFF 2                  // SS_DISABLE
#define ALTSTACK_OFF_BIT 1

#define SIGNAL_BUS 7
#define ACTION_FN 0                     // struct sigaction
#define ACTION_MASK 8
#define ACTION_FLAGS 136
#define ACTION_BYTES 152
#define ACTION_ROOM 160                 // in a frame
#define ONSTACK 0x08000000
#define NODEFER 0x40000000
#define SIGINFO 0x4
#define INFO_ADDRESS 16                 // siginfo_t
#define CONTEXT_MACHINE 176             // the thread state inside of ucontext_t
#define MACHINE_X0 8
#define MACHINE_FP 240
#define MACHINE_LR 248
#define MACHINE_SP 256
#define MACHINE_PC 264
#define MASK_ADD 0                         // SIG_BLOCK, SIG_SETMASK
#define MASK_SET 2
// Signals that come from outside: all but the five faults of the machine, and two that the thread library needs
#define ASYNC_SIGNALS 0xFFFFFFFE7FFFFB27
#else
#define PAGE_BYTES 16384
#define ADDRESS_BITS 47

#define DETACHED 2
#define CLOCK_WALL 0
#define CLOCK_STEADY 8                  // CLOCK_UPTIME_RAW
#define CLOCK_PROCESS_CPU 12
#define CLOCK_THREAD_CPU 16

#define ALTSTACK_LOW 0
#define ALTSTACK_BYTES 8
#define ALTSTACK_FLAGS 16
#define ALTSTACK_OFF 4
#define ALTSTACK_OFF_BIT 2

#define SIGNAL_BUS 10
#define ACTION_FN 0
#define ACTION_MASK 8
#define ACTION_FLAGS 12
#define ACTION_BYTES 16
#define ACTION_ROOM 16
#define ONSTACK 1
#define NODEFER 0x10
#define SIGINFO 0x40
#define INFO_ADDRESS 24
#define CONTEXT_MACHINE 48              // address of the thread state
#define MACHINE_X0 16
#define MACHINE_FP 248
#define MACHINE_LR 256
#define MACHINE_SP 264
#define MACHINE_PC 272
#define MASK_ADD 1
#define MASK_SET 3
#define ASYNC_SIGNALS (0xFFFFFFFF - (1 << 3) - (1 << 4) - (1 << 7) - (1 << 9) - (1 << 10))
#endif

// ---- where things stand ------------------------------------------------------------------------------------------------
// The image writer takes only the pieces a program needs. On macOS a piece reaches from one name to the next one, on
// Linux every piece is a section of its own; so on both no piece may run on into the next one
#ifdef __ELF__
.set rt_piece, 0
#endif

// Code of the piece that was begun last. It is a section of its own, because the handler of faults has to tell this
// code from that of the C library
.macro CODE
#ifdef __ELF__
.section rt_code,"ax",@progbits,unique,rt_piece
#else
.section __TEXT,__rt,regular,pure_instructions
#endif
.endm

.macro PIECE
#ifdef __ELF__
.set rt_piece, \@ + 1
#endif
CODE
.endm

// A routine that everybody may call, and one for the other files of the runtime
.macro PUBLIC name
#ifdef __ELF__
.globl \name
.type \name, %function
\name:
.globl _\name
.hidden _\name
.type _\name, %function
#else
.globl _\name
#endif
_\name:
.endm

.macro PRIVATE name
.globl _\name
#ifdef __ELF__
.hidden _\name
.type _\name, %function
#else
.private_extern _\name
#endif
_\name:
.endm

// A row of the table of all routines, for rt_symbol
.macro SYMBOL_ROW name
#ifdef __ELF__
.section rt_syms,"aw",@progbits
.p2align 3
.quad Lsym_\name, _\name
.section rt_names,"a",@progbits
#else
.section __DATA,__rt_syms,regular,no_dead_strip
.p2align 3
.quad Lsym_\name, _\name
.section __TEXT,__cstring,cstring_literals
#endif
Lsym_\name:
.asciz "\name"
.endm

// Texts, tables that stay as they are, variables with a first value
.macro TEXTS
#ifdef __ELF__
.section .rodata,"a",@progbits
#else
.section __TEXT,__cstring,cstring_literals
#endif
.endm

.macro CONSTANTS
#ifdef __ELF__
.section .rodata,"a",@progbits
#else
.section __TEXT,__const
#endif
.endm

.macro VARIABLES
#ifdef __ELF__
.section .data,"aw",@progbits
#else
.section __DATA,__data
#endif
.endm

// Memory that begins with zeros: for one file, and for all files of the runtime. The current section stays
.macro ZEROS symbol, bytes, align
#ifdef __ELF__
.pushsection .bss,"aw",@nobits,unique,\@ + 1
.p2align \align
\symbol:
.zero \bytes
.popsection
#else
// Pack small startup globals together. Keep large, mostly untouched
// buffers in a separate zero-fill section so they do not split hot pages.
.if (\bytes) >= 4096
.zerofill __DATA, __rt_large, \symbol, \bytes, \align
.else
.zerofill __DATA, __rt_small, \symbol, \bytes, \align
.endif
#endif
.endm

.macro SHARED_ZEROS symbol, bytes, align
ZEROS \symbol, \bytes, \align
#ifdef __ELF__
.hidden \symbol
#else
.private_extern \symbol
#endif
.globl \symbol
.endm

// ---- addresses -----------------------------------------------------------------------------------------------------------
.macro ADDRESS reg, symbol
#ifdef __ELF__
    adrp \reg, \symbol
    add \reg, \reg, :lo12:\symbol
#else
    adrp \reg, \symbol@PAGE
    add \reg, \reg, \symbol@PAGEOFF
#endif
.endm

// \reg = what stands at the symbol; \page is changed. \reg may have 32 bits
.macro FETCH reg, page, symbol
#ifdef __ELF__
    adrp \page, \symbol
    ldr \reg, [\page, :lo12:\symbol]
#else
    adrp \page, \symbol@PAGE
    ldr \reg, [\page, \symbol@PAGEOFF]
#endif
.endm

// First byte and end of the code of the runtime, and of the table of its routines
.macro CODE_BORDERS low, high
#ifdef __ELF__
.hidden __start_rt_code
.hidden __stop_rt_code
    ADDRESS \low, __start_rt_code
    ADDRESS \high, __stop_rt_code
#else
    ADDRESS \low, section$start$__TEXT$__rt
    ADDRESS \high, section$end$__TEXT$__rt
#endif
.endm

.macro SYMBOL_BORDERS low, high
#ifdef __ELF__
.hidden __start_rt_syms
.hidden __stop_rt_syms
    ADDRESS \low, __start_rt_syms
    ADDRESS \high, __stop_rt_syms
#else
    ADDRESS \low, section$start$__DATA$__rt_syms
    ADDRESS \high, section$end$__DATA$__rt_syms
#endif
.endm

// \reg = a number that does not fit into one mov
.macro NUMBER reg, value
    mov \reg, #((\value) & 0xffff)
    .if ((\value) >> 16) & 0xffff
    movk \reg, #(((\value) >> 16) & 0xffff), lsl #16
    .endif
    .if ((\value) >> 32) & 0xffff
    movk \reg, #(((\value) >> 32) & 0xffff), lsl #32
    .endif
    .if ((\value) >> 48) & 0xffff
    movk \reg, #(((\value) >> 48) & 0xffff), lsl #48
    .endif
.endm

// ---- threads -----------------------------------------------------------------------------------------------------------------
// Record of this thread; to \none when it has none yet. macOS: the key of the thread library is also the place of its
// value in the memory of the thread. Linux: a variable that every thread has
.macro THREAD reg, tmp, none
#ifdef __ELF__
    mrs \reg, TPIDR_EL0
    adrp \tmp, :gottprel:_rt__own
    ldr \tmp, [\tmp, :gottprel_lo12:_rt__own]
    ldr \reg, [\reg, \tmp]
    cbz \reg, \none
#else
    mrs \reg, TPIDRRO_EL0
    adrp \tmp, _rt__key@PAGE
    ldr \tmp, [\tmp, _rt__key@PAGEOFF]
    and \reg, \reg, #-8
    cbz \tmp, \none
    ldr \reg, [\reg, \tmp]
    cbz \reg, \none
#endif
.endm

// _rt__key holds the key in a form that is never zero: zero stands for "not known yet"
.macro KEY_KEEP reg, failed
#ifdef __ELF__
    add \reg, \reg, #1
#else
    cbz \reg, \failed
    lsl \reg, \reg, #3
#endif
.endm

.macro KEY_OF out, kept
#ifdef __ELF__
    sub \out, \kept, #1
#else
    lsr \out, \kept, #3
#endif
.endm

// The thread library knows the record \record under the key \kept. From now on THREAD gives it as well; macOS: it is tested
// that the direct way gives the same answer as the library
.macro OWN_SET record, kept, tmp, tmp2, failed
#ifdef __ELF__
    mrs \tmp, TPIDR_EL0
    adrp \tmp2, :gottprel:_rt__own
    ldr \tmp2, [\tmp2, :gottprel_lo12:_rt__own]
    str \record, [\tmp, \tmp2]
#else
    mrs \tmp, TPIDRRO_EL0
    and \tmp, \tmp, #-8
    ldr \tmp, [\tmp, \kept]
    cmp \tmp, \record
    b.ne \failed
#endif
.endm

// The thread has no record any more; on macOS the library has seen to that
.macro OWN_FORGET tmp, tmp2
#ifdef __ELF__
    OWN_SET xzr, x0, \tmp, \tmp2, 0
#endif
.endm

// Something that is different for every thread
.macro THREAD_MARK reg
#ifdef __ELF__
    mrs \reg, TPIDR_EL0
#else
    mrs \reg, TPIDRRO_EL0
#endif
.endm

// Behind ldaxr of a word somebody else will change: sleeps a moment, until then or for about a microsecond. A Linux
// kernel lets wfe go on only every 100 microseconds, and threads that wait here also look at other words
.macro WATCH
#ifdef __ELF__
    .rept 8
    isb
    .endr
#else
    wfe
#endif
.endm

// ---- signals -----------------------------------------------------------------------------------------------------------------------
// Makes the struct sigaction at sp empty. Changes v0
.macro ACTION_CLEAR
#ifdef __ELF__
    movi v0.2d, #0
    stp q0, q0, [sp]
    stp q0, q0, [sp, #32]
    stp q0, q0, [sp, #64]
    stp q0, q0, [sp, #96]
    stp q0, q0, [sp, #128]
#else
    stp xzr, xzr, [sp]
#endif
.endm

// Stores a set of signals at [\base, #\at]: 64 or 32 of them
.macro MASK_STORE mask, base, at
#ifdef __ELF__
    str x\mask, [\base, #\at]
#else
    str w\mask, [\base, #\at]
#endif
.endm

// \reg = the registers of the interrupted thread, \context = ucontext_t
.macro CONTEXT_REGISTERS reg, context
#ifdef __ELF__
    add \reg, \context, #CONTEXT_MACHINE
#else
    ldr \reg, [\context, #CONTEXT_MACHINE]
#endif
.endm
