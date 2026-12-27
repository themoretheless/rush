// The ring of a channel for plain values of up to 8 bytes. std/core/task.rush makes it at an address that 128 divides.
//
// Each side has a counter: the number of the next value that comes, or goes. Every place has a turn (after D. Vyukov): p says that the value with
// number p may be put in, p + 1 that it may be taken out. Whoever moves the counter from p to p + 1 has place p until it writes the turn.
//
// Nobody ever waits for a task of its own side. A task that loses its core between the counter and the turn holds up only those who need just that
// place. To them the ring is empty or full.
//
// Beside each counter stands a limit: all numbers below it have been seen ready. Up to SCAN places are looked at together, then the numbers below the
// limit need no look at their turn, and the lines of memory that come from the other core are read less often. This processor shows loads in their
// order, so the limit of another thread is as good as one's own, and nobody needs to know whose it is (arm64/ring.S does).
//
// Those who wait: each side counts them, and who is about to sleep sets RING_WANT_BIT in the counter of the OTHER side. That side moves its counter with
// a compare and swap of the whole word, so nobody can miss the bit who claims after it was set: he takes it away, does his work and wakes one. When the
// number that we need was claimed before we set the bit, that task may not know of us; it is done within a few instructions unless it lost its core.
// Then (result 10) we sleep for a short time only and look again. Whoever has waited and goes on asks for the others that still wait: it wakes one
// if there is something for him, else it sets the bit again. So, as long as somebody sleeps without a limit, the bit is set or a wake is on its way.
#include "rt.inc"

#define RING_COMES 0                    // the number, RING_WANT_BIT: a taker waits, RING_SHUT_BIT is set at the end
#define RING_ROOM 16                    // the places of all numbers below are free
#define RING_GOES 128                   // the number, RING_WANT_BIT: a giver waits
#define RING_THERE 144                  // the values of all numbers below are there
#define RING_MASK 256                   // places - 1
#define RING_MOST 264                   // the capacity, at most as large as the number of places
#define RING_TAKERS 272                 // how many wait for a value
#define RING_GIVERS 280                 // how many wait for room
#define RING_CELLS 384                  // a turn and a value for each place
#define RING_WANT_BIT 61
#define RING_SHUT_BIT 62

#define SCAN 64
#define LOOK_NS 50000                   // rt_ring_look gives up
#define LOOK_TOGETHER_NS 2000           // so long it waits for half a ring
#define LOOK_PAUSES 2

// \to = the place of number \n (minus RING_CELLS). r8 = mask, rdi = ring
.macro PLACE to, n
    mov \to, \n
    and \to, r8
    shl \to, 4
    add \to, rdi
.endm

// Only the number of a counter
.macro NUMBER_OF reg
    shl \reg, 3
    shr \reg, 3
.endm

// Sets RING_WANT_BIT in the counter at \counter -> rax = what it was. Changes rcx
.macro WANT counter
    mov rax, [rdi + \counter]
7771:
    mov rcx, rax
    bts rcx, RING_WANT_BIT
    lock cmpxchg [rdi + \counter], rcx
    jne 7771b
.endm

// rt_ring_put(ring, value, wait) -> 0 it is in, 2 no room, 10 no room yet, but look again soon, 3 closed; + 1 one who waits for a value has to be
// woken, + 4 one who waits for room. wait: 0 the caller comes back at once, 1 it will wait if there is no room, 2 it has waited and tries again
FUNC rt_ring_put
    mov r8, [rdi + RING_MASK]
    xor r9d, r9d                        // how often it was too late for the bit
    cmp edx, 1
    je 9f
1:  mov rax, [rdi + RING_ROOM]
    mov r10, [rdi + RING_COMES]
    mov r11, r10
    cmp r10, rax
    jae 4f                              // also when one of the bits is set
2:  // r10 = the word, r11 = its number, whose place is free
    YIELD_POINT
    mov rax, r10
    lea rcx, [r11 + 1]
    lock cmpxchg [rdi + RING_COMES], rcx
    jne 1b
    YIELD_POINT
    PLACE rax, r11
    mov [rax + RING_CELLS + 8], rsi
    mov [rax + RING_CELLS], rcx
    test edx, edx
    jnz 10f
    xor eax, eax
    bt r10, RING_WANT_BIT
    setc al
    ret
4:  bt r10, RING_SHUT_BIT
    jc 12f
    NUMBER_OF r11
    cmp r11, rax
    jb 2b
    // Which places are free from here on?
    push rbx
    push r12
    push r13
    push r14
    mov r12, [rdi + RING_MOST]
    xor ebx, ebx
5:  lea r13, [r11 + rbx]
    PLACE rcx, r13
    mov rax, [rcx + RING_CELLS]
    cmp rax, r13
    jne 6f
    cmp r12, r8
    jg 51f                              // the turns alone say when it is full
    sub r13, r12
    PLACE rcx, r13
    mov r14, [rcx + RING_CELLS]
    add r13, r8
    cmp r14, r13                        // the value of the number - capacity is out: the turn is one more than this
    jle 6f
51: inc rbx
    cmp rbx, SCAN
    jae 6f
    cmp rbx, r8
    jbe 5b
6:  lea rcx, [r11 + rbx]
    pop r14
    pop r13
    pop r12
    pop rbx
    cmp rcx, r11
    je 7f
    mov [rdi + RING_ROOM], rcx
    jmp 2b
7:  cmp rax, r11
    jg 1b                               // somebody was faster, so somebody goes on
    test edx, edx
    jnz 8f
    mov eax, 2
    ret
8:  // We wait
    YIELD_POINT
    WANT RING_GOES
    NUMBER_OF rax
    mov rcx, r11
    sub rcx, [rdi + RING_MOST]
    cmp rax, rcx
    jle 81f                             // whoever takes that value has not claimed it, so he will see the bit
    inc r9d
    cmp r9d, 2
    jb 1b
    mov eax, 10
    ret
81: mov eax, 2
    ret
9:  lock inc qword ptr [rdi + RING_GIVERS]
    jmp 1b
10: // We have waited: what about the others?
    xor r9d, r9d
    bt r10, RING_WANT_BIT
    setc r9b
    mov rax, -1
    lock xadd [rdi + RING_GIVERS], rax
    cmp rax, 1
    jbe 11f
    YIELD_POINT
    WANT RING_GOES
    NUMBER_OF rax
    mov rcx, [rdi + RING_COMES]
    NUMBER_OF rcx
    sub rcx, [rdi + RING_MOST]
    cmp rcx, rax
    jge 11f
    or r9d, 4
11: mov eax, r9d
    ret
12: test edx, edx
    jz 13f
    lock dec qword ptr [rdi + RING_GIVERS] // the end wakes the others
13: mov eax, 3
    ret

// rt_ring_take(ring, to, wait) -> 0 the value is at `to`, 2 there is none, 10 there is none yet, but look again soon, 3 there is none and none will
// come; + 1 one who waits for room has to be woken, + 4 one who waits for a value. wait as above
FUNC rt_ring_take
    mov r8, [rdi + RING_MASK]
    xor r9d, r9d
    cmp edx, 1
    je 9f
1:  mov rax, [rdi + RING_THERE]
    mov r10, [rdi + RING_GOES]
    mov r11, r10
    cmp r10, rax
    jae 4f                              // also when the bit is set
2:  // r10 = the word, r11 = its number, whose value is there
    YIELD_POINT
    mov rax, r10
    lea rcx, [r11 + 1]
    lock cmpxchg [rdi + RING_GOES], rcx
    jne 1b
    YIELD_POINT
    PLACE rax, r11
    add rcx, r8                         // the number of the next time around
    mov r11, [rax + RING_CELLS + 8]
    mov [rax + RING_CELLS], rcx
    mov [rsi], r11
    test edx, edx
    jnz 10f
    xor eax, eax
    bt r10, RING_WANT_BIT
    setc al
    ret
4:  NUMBER_OF r11
    cmp r11, rax
    jb 2b
    // Which values are there from here on?
    push rbx
    push r13
    xor ebx, ebx
5:  lea r13, [r11 + rbx]
    PLACE rcx, r13
    mov rax, [rcx + RING_CELLS]
    dec rax
    cmp rax, r13
    jne 6f
    inc rbx
    cmp rbx, SCAN
    jae 6f
    cmp rbx, r8
    jbe 5b
6:  lea rcx, [r11 + rbx]
    pop r13
    pop rbx
    cmp rcx, r11
    je 7f
    mov [rdi + RING_THERE], rcx
    jmp 2b
7:  cmp rax, r11
    jg 1b                               // somebody was faster, so somebody goes on
    // A value whose number was given out before the end is still on its way
    mov rax, [rdi + RING_COMES]
    bt rax, RING_SHUT_BIT
    jnc 71f
    NUMBER_OF rax
    cmp rax, r11
    je 12f
71: test edx, edx
    jnz 8f
    mov eax, 2
    ret
8:  // We wait
    YIELD_POINT
    WANT RING_COMES
    mov rcx, rax
    NUMBER_OF rcx
    cmp rcx, r11
    jg 82f
    bt rax, RING_SHUT_BIT
    jc 12f
    mov eax, 2                          // whoever gives that value has not claimed it, so he will see the bit
    ret
82: inc r9d
    cmp r9d, 2
    jb 1b
    mov eax, 10
    ret
9:  lock inc qword ptr [rdi + RING_TAKERS]
    jmp 1b
10: // We have waited: what about the others?
    xor r9d, r9d
    bt r10, RING_WANT_BIT
    setc r9b
    mov rax, -1
    lock xadd [rdi + RING_TAKERS], rax
    cmp rax, 1
    jbe 11f
    YIELD_POINT
    WANT RING_COMES
    bt rax, RING_SHUT_BIT
    jc 101f
    NUMBER_OF rax
    mov rcx, [rdi + RING_GOES]
    NUMBER_OF rcx
    cmp rax, rcx
    jle 11f
101:
    or r9d, 4
11: mov eax, r9d
    ret
12: test edx, edx
    jz 13f
    lock dec qword ptr [rdi + RING_TAKERS] // the end wakes the others
13: mov eax, 3
    ret

// rt_ring_leave(ring, room): a task that waited for a value (room = 0) or for room (1) was asked to end. The caller wakes the others of its side:
// the wake that it may have got belongs to one of them
FUNC rt_ring_leave
    test esi, esi
    jnz 1f
    lock dec qword ptr [rdi + RING_TAKERS]
    ret
1:  lock dec qword ptr [rdi + RING_GIVERS]
    ret

// rt_ring_look(ring, room) -> 1: look again, 0: for LOOK_NS nothing has come (room = 0) or nothing was taken out of a full ring (room = 1): sleep.
// It never takes longer. In a large ring it goes on until half of the ring has changed, but not longer than LOOK_TOGETHER_NS when there is
// something: values are then taken in a row, and the two sides do not fight for a line of memory with each of them
#define LOOK_TOGETHER 0                 // values of the counter
#define LOOK_END 8
FUNC rt_ring_look
    PROBE
    ENTER_5 16
    mov rbx, rdi
    mov r8, [rbx + RING_MASK]
    mov r9, [rbx + RING_MOST]
    test esi, esi
    mov rax, [rbx + RING_GOES]          // our counter
    cmovnz rax, [rbx + RING_COMES]
    bt rax, RING_SHUT_BIT
    jc 7f
    NUMBER_OF rax
    xor ecx, ecx
    test esi, esi
    setz cl
    add rcx, rax                        // the turn that lets us go on
    jz 1f
    test esi, esi
    jz 1f
    cmp r9, r8
    jg 1f
    // Room comes when the other counter goes on
    mov rdx, [rbx + RING_GOES]
    NUMBER_OF rdx
    mov r10, rax
    sub r10, rdx
    cmp r10, r9
    jl 1f
    lea r12, [rbx + RING_GOES]
    mov r13, rax
    sub r13, r9
    inc r13
    mov r14, r12
    mov r15, r13
    jmp 3f
1:  // r12 = near, r13 = its number when we can go on, r14, r15 = the same for the far one
    PLACE r12, rax
    add r12, RING_CELLS
    mov r13, rcx
    mov r14, r12
    mov r15, r13
    cmp r8, 63
    jb 3f
    shr r9, 1
    add rax, r9
    PLACE r14, rax                      // half a ring further on
    add r14, RING_CELLS
    add r15, r9
3:  mov edi, LOOK_NS
    call rt__ticks
    mov [rsp + LOOK_END], rax
    mov edi, LOOK_TOGETHER_NS
    call rt__ticks
    mov [rsp + LOOK_TOGETHER], rax
    call rt__counter
    add [rsp + LOOK_END], rax
    add [rsp + LOOK_TOGETHER], rax
4:  mov ecx, LOOK_PAUSES
5:  mov rax, [r14]
    NUMBER_OF rax
    cmp rax, r15
    jge 7f
    bt qword ptr [rbx + RING_COMES], RING_SHUT_BIT
    jc 7f
    pause
    dec ecx
    jnz 5b
    call rt__counter
    mov rcx, [r12]
    NUMBER_OF rcx
    cmp rcx, r13
    jl 6f
    cmp rax, [rsp + LOOK_TOGETHER]
    jge 7f
6:  cmp rax, [rsp + LOOK_END]
    jl 4b
    xor eax, eax
    LEAVE_5 16
    ret
7:  mov eax, 1
    LEAVE_5 16
    ret

// rt_ring_close(ring): nothing more is put in
FUNC rt_ring_close
    lock bts qword ptr [rdi + RING_COMES], RING_SHUT_BIT
    ret

// rt_ring_len(ring) -> values in it at some moment between the call and the return
FUNC rt_ring_len
    mov ecx, 64
1:  mov rdx, [rdi + RING_GOES]
    mov rax, [rdi + RING_COMES]
    cmp rdx, [rdi + RING_GOES]          // when nothing has gone meanwhile, both numbers held at once
    je 2f
    dec ecx
    jnz 1b
2:  NUMBER_OF rax
    NUMBER_OF rdx
    sub rax, rdx
    cmp rax, [rdi + RING_MOST]
    cmovge rax, [rdi + RING_MOST]
    ret
