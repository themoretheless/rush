// Trusted program only. Each entry stores the name, function pointer, name
// length, arity, type mask and return type. A sentinel after the last nibble
// keeps integer (zero) parameters type checked all the way to the end.
.macro IO_ENTRY
.section __TEXT,__cstring,cstring_literals
Lname_$0:
    .asciz "io_$0"
.section __DATA_CONST,__const
    .quad Lname_$0, _rush_io_$0
    // Eight arguments use the entire mask. A non-integer final
    // argument makes the last nibble itself a sufficient sentinel.
    .if ($2 == 8) && (($3 >> 28) == 0)
        .error "8-argument io builtin needs a typed final argument"
    .endif
    .long $1, $2, ($3 | ((1 << (4 * $2)) & 0xFFFFFFFF)), $4
.endm
// Variant carrying a 16-bit mutating-argument bitmask ($5) that rejects TY_CONST.
.macro IO_ENTRY_W
.section __TEXT,__cstring,cstring_literals
Lname_$0:
    .asciz "io_$0"
.section __DATA_CONST,__const
    .quad Lname_$0, _rush_io_$0
    .if ($2 == 8) && (($3 >> 28) == 0)
        .error "8-argument io builtin needs a typed final argument"
    .endif
    .long $1, ($2 | (($5) << 16)), ($3 | ((1 << (4 * $2)) & 0xFFFFFFFF)), $4
.endm
.section __DATA_CONST,__const
.p2align 3
.Lio_entries:
    IO_ENTRY mtl_open,  11, 0, 0, TY_INT
    IO_ENTRY mtl_close, 12, 1, 0, TY_INT
    IO_ENTRY mtl_name,  11, 1, 0, TY_STR
    IO_ENTRY mtl_info,  11, 2, 0, TY_INT
    IO_ENTRY mtl_compile,14, 3, 0x880, TY_INT
    IO_ENTRY mtl_buffer,13, 2, 0, TY_INT
    IO_ENTRY mtl_view_i64,15, 1, 0, TY_I64_BUF
    IO_ENTRY mtl_view_f64,15, 1, 0, TY_F64_BUF
    IO_ENTRY mtl_view_u8,14, 1, 0, TY_U8_BUF
    IO_ENTRY mtl_upload,13, 5, 0x700, TY_INT
    IO_ENTRY_W mtl_read, 11, 5, 0x700, TY_INT, 0x04
    IO_ENTRY mtl_run,   10, 6, 0x50, TY_INT
    IO_ENTRY mtl_dispatch_async,21, 6, 0x50, TY_INT
    IO_ENTRY mtl_wait,  11, 1, 0, TY_INT
    IO_ENTRY mtl_error, 12, 0, 0, TY_STR
    IO_ENTRY ort_open, 11, 3, TY_STR, TY_INT
    IO_ENTRY ort_close,12, 1, 0, TY_INT
    IO_ENTRY ort_name, 11, 2, 0, TY_STR
    IO_ENTRY_W ort_run, 10, 5, 0x75000, TY_INT, 0x10
    IO_ENTRY serial, 9, 0, 0, TY_INT
    IO_ENTRY region,   9, 1, 0, TY_INT
    IO_ENTRY used,     7, 1, 0, TY_INT
    IO_ENTRY lease,    8, 2, 0, TY_INT
    IO_ENTRY release, 10, 1, 0, TY_INT
    IO_ENTRY rewind,   9, 1, 0, TY_INT
    IO_ENTRY reset,    8, 1, 0, TY_INT
    IO_ENTRY isatty,  9, 1, 0, TY_INT
    IO_ENTRY source,   9, 0, 0, TY_STR
    IO_ENTRY env,      6, 1, TY_STR, TY_STR
    IO_ENTRY argc,     7, 0, 0, TY_INT
    IO_ENTRY arg,      6, 1, 0, TY_STR
    IO_ENTRY string,   9, 3, TY_U8_BUF, TY_STR
    IO_ENTRY realpath, 11, 1, TY_STR, TY_STR
    IO_ENTRY open,     7, 2, TY_STR, TY_INT
    IO_ENTRY_W listdir, 10, 2, 0x78, TY_INT, 0x02
    IO_ENTRY stat,     7, 2, TY_STR, TY_INT
    IO_ENTRY_W aead,    7, 8, 0x70077770, TY_INT, 0x80
    IO_ENTRY_W sha256,  9, 4, 0x7007, TY_INT, 0x08
    IO_ENTRY_W hmac256,10, 5, 0x70707, TY_INT, 0x10
    IO_ENTRY_W gzip,    7, 5, 0x70070, TY_INT, 0x10
    IO_ENTRY_W zstd,    7, 5, 0x70070, TY_INT, 0x10
    IO_ENTRY compare, 10, 5, 0x00707, TY_INT
    IO_ENTRY_W mask64,  9, 6, 0x500005, TY_INT, 0x20
    IO_ENTRY_W compact64,12, 5, 0x55005, TY_INT, 0x10
    IO_ENTRY mmap,     7, 1, TY_STR, (TY_CONST | TY_U8_BUF)
    IO_ENTRY map,      6, 3, 0, TY_U8_BUF
    IO_ENTRY rmdir,    8, 1, TY_STR, TY_INT
    IO_ENTRY mkdir,    8, 1, TY_STR, TY_INT
    IO_ENTRY rename,   9, 2, 0x88, TY_INT
    IO_ENTRY unlink,   9, 1, TY_STR, TY_INT
    IO_ENTRY_W pread,   8, 5, 0x70, TY_INT, 0x02
    IO_ENTRY_W read,    7, 4, 0x70, TY_INT, 0x02
    IO_ENTRY write,    8, 4, 0x70, TY_INT
    IO_ENTRY seek,     7, 3, 0, TY_INT
    IO_ENTRY sync,     7, 1, 0, TY_INT
    IO_ENTRY truncate, 11, 2, 0, TY_INT
    IO_ENTRY close,    8, 1, 0, TY_INT
    IO_ENTRY_W tokens,  9, 3, 0x507, TY_INT, 0x04
    IO_ENTRY run,      6, 4, TY_U8_BUF, TY_INT
    IO_ENTRY spawn,    8, 3, TY_U8_BUF, TY_INT
    IO_ENTRY tls_make, 11, 3, 0x880, TY_INT
    IO_ENTRY tls_start,12, 3, 0x800, TY_INT
    IO_ENTRY_W tls_step,11, 5, 0x700, TY_INT, 0x04
    IO_ENTRY tls_free, 11, 1, 0, TY_INT
    IO_ENTRY tls_alpn, 11, 2, 0x80, TY_INT
    IO_ENTRY tls_proto,12, 1, 0, TY_STR
    IO_ENTRY_W tls_net, 10, 6, 0x700, TY_INT, 0x04
    IO_ENTRY tls_make_mem,     15, 5, 0x07070, TY_INT
    IO_ENTRY tls_set_identity, 19, 5, 0x07070, TY_INT
    IO_ENTRY tls_set_client_ca,20, 4, 0x0070,  TY_INT
    IO_ENTRY_W tls_peer_cert,  16, 3, 0x070,   TY_INT, 0x02
    IO_ENTRY tls_info,         11, 2, 0,       TY_STR
    IO_ENTRY quic_ctx, 11, 4, 0x8880, TY_INT
    IO_ENTRY quic_listen,14, 3, 0x80, TY_INT
    IO_ENTRY quic_port,12, 1, 0, TY_INT
    IO_ENTRY quic_accept,14, 2, 0, TY_INT
    IO_ENTRY quic_dial,12, 4, 0x80, TY_INT
    IO_ENTRY quic_stream,14, 2, 0, TY_INT
    IO_ENTRY quic_accept_stream,21, 2, 0, TY_INT
    IO_ENTRY_W quic_read,12, 5, 0x70, TY_INT, 0x02
    IO_ENTRY quic_write,13, 6, 0x70, TY_INT
    IO_ENTRY quic_close,13, 1, 0, TY_INT
    IO_ENTRY_W ip_bytes,11, 2, 0x78, TY_INT, 0x02
    IO_ENTRY listen,   9, 3, TY_STR, TY_INT
    IO_ENTRY dial,     7, 2, TY_STR, TY_INT
    IO_ENTRY accept,   9, 1, 0, TY_INT
    IO_ENTRY socket,   9, 2, 0, TY_INT
    IO_ENTRY shutdown,11, 2, 0, TY_INT
    IO_ENTRY_W random,  9, 3, TY_U8_BUF, TY_INT, 0x01
    IO_ENTRY_W poll,    7, 3, TY_U8_BUF, TY_INT, 0x01
    IO_ENTRY wait,     7, 3, 0, TY_INT
    IO_ENTRY sleep,    8, 1, 0, TY_INT
    IO_ENTRY net_dial, 11, 3, TY_STR, TY_INT
    IO_ENTRY net_accept,13, 2, 0, TY_INT
    IO_ENTRY_W net_read,11, 5, 0x70, TY_INT, 0x02
    IO_ENTRY net_write,12, 5, 0x70, TY_INT
    IO_ENTRY reap,     7, 2, 0, TY_INT
    IO_ENTRY now_ms,   9, 0, 0, TY_INT
    IO_ENTRY ticks,    8, 0, 0, TY_INT
    IO_ENTRY cpu_ns,   9, 0, 0, TY_INT
    IO_ENTRY ln1p32,   9, 1, TY_FLOAT, TY_FLOAT
    IO_ENTRY ln32,     7, 1, TY_FLOAT, TY_FLOAT
    IO_ENTRY_W sparse_tile8, 15, 7, 0x7007, TY_FLOAT, 0x08
    IO_ENTRY_W scatter32, 12, 6, 0x7007, TY_INT, 0x08
    IO_ENTRY_W words8,  9, 4, 0x5007, TY_INT, 0x08
    IO_ENTRY token8,   9, 4, 0x7007, TY_INT
    IO_ENTRY_W concat8,10, 4, 0x5707, TY_INT, 0x01
    IO_ENTRY_W gather8,10, 8, 0x55700557, TY_INT, 0xE0
    IO_ENTRY_W ramp64,  9, 6, TY_I64_BUF, TY_INT, 0x01
    IO_ENTRY_W top64,   8, 6, 0x65076, TY_INT, 0x18
    IO_ENTRY_W tile8x4,10, 6, 0x707, TY_INT, 0x04
    IO_ENTRY_W normalize32, 14, 4, 0x76, TY_INT, 0x02
    IO_ENTRY_W tile8,   8, 6, 0x707, TY_INT, 0x04
    IO_ENTRY_W matvec8,10, 8, 0x66000707, TY_INT, 0x80
    IO_ENTRY neumaier,11, 3, TY_F64_BUF, TY_FLOAT
    IO_ENTRY dot32x,   9, 5, 0x707, TY_FLOAT
    IO_ENTRY doti8,    8, 5, 0x707, TY_INT
    IO_ENTRY_W unit8,   8, 5, 0x707, TY_FLOAT, 0x04
    IO_ENTRY_W pack_i8,10, 5, 0x707, TY_INT, 0x04
    IO_ENTRY dot32,    8, 4, TY_U8_BUF, TY_FLOAT
    IO_ENTRY asin,     7, 1, TY_FLOAT, TY_FLOAT
    IO_ENTRY ln,       5, 1, TY_FLOAT, TY_FLOAT
    IO_ENTRY mulhi,    8, 2, 0, TY_INT
    IO_ENTRY umod,     7, 2, 0, TY_INT
    IO_ENTRY bits,     7, 1, TY_FLOAT, TY_INT
    IO_ENTRY double,   9, 1, 0, TY_FLOAT
    IO_ENTRY bits32,   9, 1, TY_FLOAT, TY_INT
    IO_ENTRY float32, 10, 1, 0, TY_FLOAT
    IO_ENTRY parse,    8, 1, TY_STR, TY_FLOAT
    IO_ENTRY_W format,  9, 3, 0x107, TY_INT, 0x01
    IO_ENTRY_W short32,10, 3, 0x107, TY_INT, 0x01
    IO_ENTRY_W shortest,11, 3, 0x107, TY_INT, 0x01
    .quad 0
.text
.p2align 2
#include "template.inc"
.Lp_io:
    ldr x9, [x19, #COMP_ALLOW_IO]
    cbz x9, .Lp_user_call
    // IO_ENTRY prepends "io_" to every table name, so any other callee
    // cannot match and skips the linear scan.
    ldr w9, [x20, #TOK_LEN_OFF]
    cmp w9, #3
    b.lo .Lp_record_io
    ldr x10, [x20, #TOK_PTR_OFF]
    ldrh w11, [x10]
    ldrb w12, [x10, #2]
    orr w11, w11, w12, lsl #16
    movz w12, #('i' | ('o' << 8))
    movk w12, #'_', lsl #16
    cmp w11, w12
    b.ne .Lp_record_io
    adrp x21, .Lio_entries@PAGE
    add x21, x21, .Lio_entries@PAGEOFF
1:
    ldr x1, [x21]
    cbz x1, .Lp_record_io
    ldr w2, [x21, #16]
    mov x0, x20
    bl .Ltok_eq
    cbnz w0, 2f
    add x21, x21, #32
    b 1b
2:
    ldr x1, [x21, #8]
    ldp w0, w2, [x21, #20]
    bl .Lemit_checked_gp
    ldr w0, [x21, #28]
    mov w1, #0
    b .Lp_done
