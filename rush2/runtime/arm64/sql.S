// The SQLite of the system, opened when the first database is. std/sql.rush calls its functions by the numbers of the table below; a call may
// read the disk or wait for another process, so the pool may use the core for something else meanwhile.
#include "sys.inc"

#define ERR_SQL 1010                    // this system has no SQLite, or one that is too old

TEXTS
Llibrary:
#ifdef __ELF__
    .asciz "libsqlite3.so.0"            // where the system keeps its libraries
#else
    .asciz "/usr/lib/libsqlite3.dylib"
#endif

// The name of each function and what it gives: 0 = 32 bits with a sign, 1 = 64 bits, 2 = a float, given as its bits
CONSTANTS
Lnames:
.set count, 0
.macro NAME gives, text
.byte \gives
.asciz "\text"
.set count, count + 1
.endm
NAME 0, "sqlite3_open_v2"               // 0
NAME 0, "sqlite3_close_v2"
NAME 0, "sqlite3_prepare_v3"
NAME 0, "sqlite3_finalize"
NAME 0, "sqlite3_step"
NAME 0, "sqlite3_bind_parameter_count"  // 5
NAME 0, "sqlite3_bind_int64"
NAME 0, "sqlite3_bind_double"
NAME 0, "sqlite3_bind_text"
NAME 0, "sqlite3_bind_blob"
NAME 0, "sqlite3_bind_null"             // 10
NAME 0, "sqlite3_column_count"
NAME 1, "sqlite3_column_name"
NAME 0, "sqlite3_column_type"
NAME 1, "sqlite3_column_int64"
NAME 2, "sqlite3_column_double"         // 15
NAME 1, "sqlite3_column_text"
NAME 1, "sqlite3_column_blob"
NAME 0, "sqlite3_column_bytes"
NAME 1, "sqlite3_changes64"
NAME 1, "sqlite3_errmsg"                // 20
NAME 0, "sqlite3_extended_errcode"
NAME 0, "sqlite3_busy_timeout"
NAME 0, "sqlite3_limit"
NAME 0, "sqlite3_get_autocommit"
NAME 0, "sqlite3_stmt_readonly"         // 25
.set FUNCTIONS, count
#define SQL_CLOSE 1
#define SQL_FINALIZE 3

ZEROS _rt__sql_calls, FUNCTIONS * 16, 3 // address, what it gives
ZEROS _rt__sql_lock, 16, 3              // the lock; 32 bits behind it: 1 = the library is open

// rt_sql_load() -> 0 or minus ERR_SQL
FUNC rt_sql_load
    ENTER_6
    ADDRESS x19, _rt__sql_lock
    mov x0, x19
    bl _os_unfair_lock_lock
    ldr w20, [x19, #4]
    cbnz w20, 8f
    ADDRESS x0, Llibrary
    mov w1, #1
    bl _dlopen
    cbz x0, 8f
    mov x24, x0
    ADDRESS x21, Lnames
    ADDRESS x22, _rt__sql_calls
    mov w23, #0
1:  mov x0, x24
    add x1, x21, #1
    bl _dlsym
    cbz x0, 8f
    ldrb w9, [x21], #1
    stp x0, x9, [x22], #16
    mov x0, x21
    bl _strlen
    add x21, x21, x0
    add x21, x21, #1
    add w23, w23, #1
    cmp w23, #FUNCTIONS
    b.lo 1b
    mov w20, #1
    str w20, [x19, #4]
8:  mov x0, x19
    bl _os_unfair_lock_unlock
    mov x9, #-ERR_SQL
    cmp w20, #0
    csel x0, xzr, x9, ne
    LEAVE_6
    ret

// rt_sql(function, a, b, c, d, e, f) -> what the function gives. c is also the float that sqlite3_bind_double wants
FUNC rt_sql
    ENTER_10
    cmp x0, #FUNCTIONS
    b.hs 9f
    ADDRESS x9, _rt__sql_calls
    add x9, x9, x0, lsl #4
    ldp x19, x20, [x9]
    cbz x19, 9f
    mov x21, x1
    mov x22, x2
    mov x23, x3
    mov x24, x4
    mov x25, x5
    mov x26, x6
    bl _rt_block_begin
    mov x0, x21
    mov x1, x22
    mov x2, x23
    mov x3, x24
    mov x4, x25
    mov x5, x26
    fmov d0, x23
    blr x19
    sxtw x9, w0
    cmp x20, #1
    csel x19, x9, x0, lo
    fmov x9, d0
    csel x19, x9, x19, hi
    bl _rt_block_end
    mov x0, x19
    LEAVE_10
    ret
9:  mov x0, #-EINVAL
    LEAVE_10
    ret

// rt_sql_open(path, out, flags): the path ends with a zero byte; *out is the database, also when it could not be opened
FUNC rt_sql_open
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x4, #0
    mov x0, #0
    b _rt_sql

// rt_sql_prepare(database, text, n, out, next): the first command of the text; *next is the address behind it
FUNC rt_sql_prepare
    mov x6, x4
    mov x5, x3
    mov x4, #0
    mov x3, x2
    mov x2, x1
    mov x1, x0
    mov x0, #2
    b _rt_sql

// rt_sql_bind(function, statement, number, from, n): bytes or a text, of which SQLite makes a copy at once
FUNC rt_sql_bind
    mov x5, #-1
    b _rt_sql

// rt_sql_text(function, a, b, out, room) -> bytes of the text that the function gives, of which `out` has as many as fit
FUNC rt_sql_text
    ENTER_6
    mov x19, x3
    mov x20, x4
    bl _rt_sql
    cbz x0, 1f
    tbnz x0, #63, 1f
    mov x21, x0
    bl _strlen
    mov x22, x0
    cmp x0, x20
    csel x2, x0, x20, lo
    mov x0, x19
    mov x1, x21
    bl _memcpy
    mov x0, x22
1:  LEAVE_6
    ret

// rt_sql_copy(function, statement, column, out, n) -> 0: copies n bytes of a text or of bytes
FUNC rt_sql_copy
    ENTER_6
    mov x19, x3
    mov x20, x4
    bl _rt_sql
    cbz x0, 1f
    cbz x20, 1f
    mov x1, x0
    mov x0, x19
    mov x2, x20
    bl _memcpy
1:  mov x0, #0
    LEAVE_6
    ret

// rt_sql_close(database) -> 0, rt_sql_end(statement) -> 0: routines that close resources
FUNC rt_sql_close
    mov x1, x0
    mov x0, #SQL_CLOSE
    b Lquiet
FUNC rt_sql_end
    mov x1, x0
    mov x0, #SQL_FINALIZE
Lquiet:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl _rt_sql
    mov x0, #0
    ldp x29, x30, [sp], #16
    ret

// rt_scope_number(scope) -> the address as a number, to ask for it later
FUNC rt_scope_number
    ret

// rt_scope_inside(scope) -> 1: the code runs in this scope, in one inside of it, or in a task that was started there
FUNC rt_scope_inside
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    str x19, [sp, #16]
    mov x19, x0
    bl _rt__thread
    ldr x9, [x0, #THREAD_SCOPE]
1:  cbz x9, 2f
    cmp x9, x19
    b.eq 3f
    ldr x9, [x9, #SCOPE_OUTER]
    b 1b
2:  mov x0, #0
    b 4f
3:  mov x0, #1
4:  ldr x19, [sp, #16]
    ldp x29, x30, [sp], #32
    ret
