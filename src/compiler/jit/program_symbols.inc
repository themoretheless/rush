// Build RushSymEntry[] + contiguous NUL-terminated name strings in one malloc block on RushAsmProg.
// Input: x19 = RushComp*, x23 = RushAsmProg*
.Lbuild_prog_symtab:
    stp x29, x30, [sp, #-80]!
    mov x29, sp
    stp x20, x21, [sp, #16]
    stp x22, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]

    ldr x20, [x19, #COMP_NSPECS]
    mov x21, #1                 // nsyms (entry 0 = <main>)
    mov x22, #7                 // str_bytes ("<main>\0")
    mov x24, #0                 // i
1:
    cmp x24, x20
    b.hs 2f
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x24, #5
    add x2, x2, x3
    ldr x4, [x2, #FNSPEC_CODE_OFF]
    ldr x5, [x2, #FNSPEC_END_OFF]
    cmp x5, x4
    b.ls 10f
    add x21, x21, #1
    ldr w3, [x2, #FNSPEC_FN_OFF]
    cmp w3, #0
    b.lt 11f
    add x4, x19, #COMP_FNS_OFF
    lsl x5, x3, #6
    add x4, x4, x5
    ldr w6, [x4, #FNDEF_LEN_OFF]
    add x22, x22, x6
    add x22, x22, #1
    b 10f
11:
    add x22, x22, #8            // "<thunk>\0"
10:
    add x24, x24, #1
    b 1b
2:
    lsl x25, x21, #5            // entries_bytes = nsyms * 32
    add x0, x25, x22
    bl _malloc
    cbz x0, .Lbps_done
    str x0, [x23, #PROG_SYMTAB_OFF]
    str x21, [x23, #PROG_NSYMS_OFF]

    mov x24, x0                 // cur_entry
    add x25, x0, x25            // cur_str
    ldr x26, [x19, #COMP_CODE]

    // Entry 0: <main>
    ldr x9, [x19, #COMP_MAIN_LEN]
    add x10, x26, x9, lsl #2
    stp x26, x10, [x24, #0]
    str x25, [x24, #16]
    mov x11, #1
    str x11, [x24, #24]
    mov x0, x25
    adrp x1, .Ls_main_sym@PAGE
    add x1, x1, .Ls_main_sym@PAGEOFF
    mov x2, #7
    bl _memcpy
    add x25, x25, #7
    add x24, x24, #32

    // Remaining entries from FnSpecs
    mov x27, #0                 // i
3:
    cmp x27, x20
    b.hs .Lbps_done
    mov x2, #COMP_SPECS_OFF
    add x2, x19, x2
    lsl x3, x27, #5
    add x2, x2, x3
    ldr x4, [x2, #FNSPEC_CODE_OFF]
    ldr x5, [x2, #FNSPEC_END_OFF]
    cmp x5, x4
    b.ls 39f
    add x9, x26, x4, lsl #2
    add x10, x26, x5, lsl #2
    stp x9, x10, [x24, #0]
    ldr w3, [x2, #FNSPEC_FN_OFF]
    cmp w3, #0
    b.lt 31f
    add x4, x19, #COMP_FNS_OFF
    lsl x5, x3, #6
    add x28, x4, x5             // fndef
    ldr w2, [x28, #FNDEF_LEN_OFF]
    uxtw x2, w2
    ldr x1, [x28, #FNDEF_PTR_OFF]
    mov x0, x25
    stp x2, xzr, [sp, #-16]!
    bl _memcpy
    ldp x2, xzr, [sp], #16
    strb wzr, [x25, x2]
    str x25, [x24, #16]
    add x25, x25, x2
    add x25, x25, #1
    // Compute 1-based line number in user src if tok >= COMP_USER_TOK
    ldr x9, [x28, #FNDEF_TOK_OFF]
    ldr x10, [x19, #COMP_USER_TOK]
    mov x11, #0
    cmp x9, x10
    b.lo 32f
    ldr x12, [x19, #COMP_TOKS]
    lsl x9, x9, #5
    add x12, x12, x9
    ldr x13, [x12, #TOK_PTR_OFF]
    ldr x14, [x19, #COMP_SRC_PTR]
    ldr x15, [x19, #COMP_SRC_LEN]
    add x15, x14, x15
    cmp x13, x14
    b.lo 32f
    cmp x13, x15
    b.hs 32f
    ldr w11, [x12, #TOK_LINE_OFF]
32:
    str x11, [x24, #24]
    b 38f
31:
    str x25, [x24, #16]
    str xzr, [x24, #24]
    mov x0, x25
    adrp x1, .Ls_thunk_sym@PAGE
    add x1, x1, .Ls_thunk_sym@PAGEOFF
    mov x2, #8
    bl _memcpy
    add x25, x25, #8
38:
    add x24, x24, #32
39:
    add x27, x27, #1
    b 3b
.Lbps_done:
    ldp x27, x28, [sp, #64]
    ldp x25, x26, [sp, #48]
    ldp x22, x24, [sp, #32]
    ldp x20, x21, [sp, #16]
    ldp x29, x30, [sp], #80
    ret
