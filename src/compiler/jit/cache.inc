// Acquire a cached 6 MiB RushComp or fall back to anonymous mmap.
.Lcomp_acquire:
    adrp x8, .Lcomp_cache@PAGE
    add x8, x8, .Lcomp_cache@PAGEOFF
1:
    ldaxr x0, [x8]
    cbz x0, 2f
    stlxr w9, xzr, [x8]
    cbnz w9, 1b
    ret
2:
    clrex
    mov x0, #0
    mov x1, #COMP_SIZE
    mov x2, #3                  // PROT_READ | PROT_WRITE
    mov x3, #0x1002             // MAP_ANON | MAP_PRIVATE
    mov x4, #-1
    mov x5, #0
    b _mmap

// Zero used RushComp regions and return it to the single-slot cache.
// Input: x0 = RushComp*
.Lcomp_release:
    stp x29, x30, [sp, #-32]!
    mov x29, sp
    stp x19, x20, [sp, #16]
    mov x19, x0

    ldr x0, [x19, #COMP_COMPTIME_BUF]
    cbz x0, .Lcr_no_ct_buf
    str xzr, [x19, #COMP_COMPTIME_BUF]
    bl _free
.Lcr_no_ct_buf:

    ldr x20, [x19, #COMP_NFNS]
    cbz x20, 1f
    cmp x20, #256
    b.hi .Lcr_bzero_fn_idx
    add x8, x19, #COMP_FNS_OFF
    add x9, x19, #COMP_FN_INDEX
    mov w10, #16383
    mov x11, x20
.Lcr_fn_hash_loop:
    ldr w13, [x8, #FNDEF_RECV_SID_OFF]
    ldr x12, [x8, #FNDEF_HASH_OFF]
    add x8, x8, #FNDEF_SIZE
    cbnz w13, .Lcr_fn_next
.Lcr_fn_probe:
    and w12, w12, w10
    ldr w13, [x9, x12, lsl #2]
    cbz w13, .Lcr_fn_next
    str wzr, [x9, x12, lsl #2]
    add w12, w12, #1
    b .Lcr_fn_probe
.Lcr_fn_next:
    subs x11, x11, #1
    b.ne .Lcr_fn_hash_loop
    b .Lcr_clear_fns
.Lcr_bzero_fn_idx:
    add x0, x19, #COMP_FN_INDEX
    mov x1, #65536
    bl _bzero
.Lcr_clear_fns:
    add x0, x19, #COMP_FNS_OFF
    lsl x1, x20, #6
    bl _bzero
1:
    ldr x20, [x19, #COMP_NSPECS]
    cbz x20, 2f
    mov x0, #COMP_SPECS_OFF
    add x0, x19, x0
    lsl x1, x20, #5
    bl _bzero
    add x0, x19, #COMP_MASKS_OFF
    lsl x1, x20, #4
    bl _bzero
    mov x0, #COMP_TMASKS_OFF
    add x0, x19, x0
    lsl x1, x20, #4
    bl _bzero
2:
    ldr x20, [x19, #COMP_NSTRUCTS]
    cbz x20, 3f
    mov x0, #COMP_STRUCTS_OFF
    add x0, x19, x0
    lsl x1, x20, #11
    bl _bzero
    add x0, x19, #COMP_STRUCT_INDEX
    mov x1, #4096
    bl _bzero
3:
    ldr x20, [x19, #COMP_NGSTRUCTS]
    cbz x20, 4f
    mov x0, #COMP_GSTRUCTS_OFF
    add x0, x19, x0
    lsl x1, x20, #8
    bl _bzero
    mov x0, #COMP_GSTRUCT_INDEX
    add x0, x19, x0
    mov x1, #2048
    bl _bzero
4:
    ldr x20, [x19, #COMP_NTRAITS]
    cbz x20, 41f
    mov x0, #COMP_TRAITS_OFF
    add x0, x19, x0
    mov x1, #TRAIT_SIZE
    mul x1, x20, x1
    bl _bzero
41:
    ldr x20, [x19, #COMP_NTIMPLS]
    cbz x20, 42f
    mov x0, #COMP_TIMPLS_OFF
    add x0, x19, x0
    lsl x1, x20, #6
    bl _bzero
42:
    ldr x20, [x19, #COMP_CALL_SEQ]
    cbz x20, 43f
    mov x0, #COMP_CALL_HINTS
    add x0, x19, x0
    mov x1, #(CALL_HINTS * 16)
    bl _bzero
43:
    mov x0, x19
    mov x1, #4096
    bl _bzero

    adrp x8, .Lcomp_cache@PAGE
    add x8, x8, .Lcomp_cache@PAGEOFF
5:
    ldaxr x0, [x8]
    stlxr w9, x19, [x8]
    cbnz w9, 5b
    cbz x0, 6f
    mov x1, #COMP_SIZE
    bl _munmap
6:
    bl .Lensure_cache_atexit
    ldp x19, x20, [sp, #16]
    ldp x29, x30, [sp], #32
    ret

// Acquire a cached 16 MiB MAP_JIT mapping or fall back to mmap.
.Ljit_acquire:
    adrp x8, .Ljit_cache@PAGE
    add x8, x8, .Ljit_cache@PAGEOFF
1:
    ldaxr x0, [x8]
    cbz x0, 2f
    stlxr w9, xzr, [x8]
    cbnz w9, 1b
    ret
2:
    clrex
    mov x0, #0
    mov x1, #MAP_JIT_BYTES
    mov x2, #SYS_PROT_RWX
    mov x3, #SYS_MAP_JIT_FLAGS
    mov x4, #-1
    mov x5, #0
    b _mmap

// Return a 16 MiB MAP_JIT mapping to the single-slot cache.
// Input: x0 = code ptr
.Ljit_release:
    cbz x0, 2f
    adrp x8, .Ljit_cache@PAGE
    add x8, x8, .Ljit_cache@PAGEOFF
1:
    ldaxr x10, [x8]
    stlxr w9, x0, [x8]
    cbnz w9, 1b
    cbz x10, 3f
    mov x0, x10
    mov x1, #MAP_JIT_BYTES
    b _munmap
3:
    adrp x8, .Lcomp_atexit_done@PAGE
    add x8, x8, .Lcomp_atexit_done@PAGEOFF
    ldar w9, [x8]
    cbz w9, .Lensure_cache_atexit
2:
    ret

.Lcomp_jit_cache_fini:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x8, .Lcomp_cache@PAGE
    add x8, x8, .Lcomp_cache@PAGEOFF
    mov x9, #0
    swpal x9, x0, [x8]
    cbz x0, 1f
    mov x1, #COMP_SIZE
    bl _munmap
1:
    adrp x8, .Ljit_cache@PAGE
    add x8, x8, .Ljit_cache@PAGEOFF
    mov x9, #0
    swpal x9, x0, [x8]
    cbz x0, 2f
    mov x1, #MAP_JIT_BYTES
    bl _munmap
2:
    ldp x29, x30, [sp], #16
    ret

.Lensure_cache_atexit:
    adrp x8, .Lcomp_atexit_done@PAGE
    add x8, x8, .Lcomp_atexit_done@PAGEOFF
    ldar w9, [x8]
    cbnz w9, 9f
    mov w10, #1
    swpal w10, w9, [x8]
    cbnz w9, 9f
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x0, .Lcomp_jit_cache_fini@PAGE
    add x0, x0, .Lcomp_jit_cache_fini@PAGEOFF
    mov x1, #0
    adrp x2, ___dso_handle@PAGE
    add x2, x2, ___dso_handle@PAGEOFF
    bl ___cxa_atexit
    ldp x29, x30, [sp], #16
9:
    ret
