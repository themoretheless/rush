// Compile-time upper bound for the private stack arena. Charge both
// sides of a branch. Unknown counts and nested loops revoke the fast
// path. Runtime reserve instructions always check the actual bound too.
LboundedReserve:
    callq LaccountReserve
    jmp Lreserve

// eax = bytes, including the descriptor. Buffer literals know this count
// only at their closing bracket, after they have emitted Lreserve.
LaccountReserve:
    testl $RX_LOCAL,FEATURES(%r13)
    jz 2f
    cmpl $0,STAGE_DEPTH(%rbp)  // a callback can run once per element
    jne 3f
    movl LOCAL_TRIPS(%rbp),%ecx
    testl %ecx,%ecx
    jz 1f
    imull %ecx,%eax
    jo 3f
1:  addl %eax,LOCAL_BYTES(%rbp)
    jc 3f
    cmpl $(LOCAL_SIZE-ARENA_DATA),LOCAL_BYTES(%rbp)
    jbe 2f
    cmpl $(LOCAL_EXTENT-ARENA_DATA),LOCAL_BYTES(%rbp)
    ja 3f
    orl $RX_EXTENDED,FEATURES(%r13)
2:  retq
3:  andl $~RX_LOCAL,FEATURES(%r13)
    retq

// Match the exact, half-open literal form accepted by Lfor. Only the
// body repeats. The slot is armed after emitting the increment itself.
LcountTrips:
    testl $RX_LOCAL,FEATURES(%r13)
    jz 3f
    cmpq $0,LOOP(%rbp)
    jne 2f
    cmpl $TOK_KW_FOR,(%r14)
    jne 2f
    cmpl $TOK_IDENT,STEP(%r14)
    jne 2f
    cmpl $TOK_KW_IN,(2*STEP)(%r14)
    jne 2f
    cmpl $TOK_INT,(3*STEP)(%r14)
    jne 2f
    cmpl $TOK_DOTDOT,(4*STEP)(%r14)
    jne 2f
    cmpl $TOK_INT,(5*STEP)(%r14)
    jne 2f
    cmpl $TOK_LBRACE,(6*STEP)(%r14)
    jne 2f
    movq (5*STEP+8)(%r14),%rax
    subq (3*STEP+8)(%r14),%rax
    jo 2f
    cmpq $(LOCAL_EXTENT/24),%rax
    ja 2f
    movl %eax,LOCAL_TRIPS(%rbp)
    retq
2:  andl $~RX_LOCAL,FEATURES(%r13)
3:  retq
