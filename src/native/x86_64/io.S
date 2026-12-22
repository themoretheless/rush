#include "layout.inc"
#include "io_types.inc"
.text
.zerofill __DATA,__bss,Largc,8,3
.zerofill __DATA,__bss,Largv,8,3
.zerofill __DATA,__bss,Lsource,8,3
.private_extern _rx_io_args
_rx_io_args:
    movq %rdi,Largc(%rip)
    movq %rsi,Largv(%rip)
    movq %rdx,Lsource(%rip)
    retq

// Fixed-width signature shared by I/O, byte operations and math.
#define BUILTIN8(name,entry,gate,out,n,a,b,c,d,e,f,g,h) \
    .private_extern _rx_builtin_ ## name ; _rx_builtin_ ## name: ; \
    .if n > 8 ; .error "intrinsic exceeds the eight-argument calling convention" ; .endif ; \
    9: .quad entry ; .byte gate,out,n,a,b,c,d,e,f,g,h ; .asciz #name ; .space IO_SIZE-(.-9b)
#define BUILTIN6(name,entry,gate,out,n,a,b,c,d,e,f) \
    BUILTIN8(name,entry,gate,out,n,a,b,c,d,e,f,TY_INT,TY_INT)
#define BUILTIN(name,entry,gate,out,n,a,b,c,d,e) \
    BUILTIN6(name,entry,gate,out,n,a,b,c,d,e,TY_INT)
.section __DATA,__const
.p2align 3
.private_extern _rx_io_table
_rx_io_table:
#include "io_signatures.inc"
    .quad 0
.text
#include "io_scratch.inc"
#include "io_spans.inc"
#include "io_bytes.inc"
#include "leases.inc"
#include "io_strings.inc"
#include "io_numbers.inc"
#include "io_files.inc"
#include "io_network.inc"
#include "scheduler_io.inc"
#include "io_tls.inc"
#include "io_digest.inc"
#include "io_zstd.inc"
#include "io_tokens.inc"
#include "io_directory.inc"
#include "io_process.inc"
#include "io_vectors.inc"
#include "io_bitmap.inc"
#include "kernels.inc"
#include "io_gather.inc"
#include "io_columnar.inc"
#include "io_grams.inc"
#include "io_quantize.inc"
#include "io_tiles.inc"
#include "io_topk.inc"
#include "io_metal.inc"
#include "io_trace.inc"

#include "math.inc"
#undef BUILTIN
#undef BUILTIN6
#undef BUILTIN8
