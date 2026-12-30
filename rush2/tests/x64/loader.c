// Runs the programs that "tool_x64 pack" wrote, each in a process of its own, and prints what the interpreter would print.
// clang -arch x86_64 -mavx2 loader.c vector_ops.S -o loader; arch -x86_64 ./loader PACK [--operands]
// For every program: "== PATH", its output, "= VALUE" for each result or "trap site N", then "exit N".
#include <dlfcn.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <sys/ucontext.h>
#include <unistd.h>

typedef uint64_t u64;
typedef int64_t i64;
static const uint8_t *at;
static u64 word(void) { u64 x; memcpy(&x, at, 8); at += 8; return x; }

static char out[1 << 16];
static size_t used;
void t_flush(void) { size_t n = used, k = 0; used = 0; while (k < n) { ssize_t w = write(1, out + k, n - k); if (w <= 0) _exit(9); k += w; } }
void t_bytes(const char *p, size_t n) { while (n) { if (used == sizeof out) t_flush(); size_t k = sizeof out - used; if (k > n) k = n; memcpy(out + used, p, k); used += k; p += k; n -= k; } }
void t_print(i64 x) { char b[32]; t_bytes(b, sprintf(b, "%lld\n", (long long)x)); }
void t_print_f64(u64 x) { char b[32]; t_bytes(b, sprintf(b, "%016llx\n", (unsigned long long)x)); }
// Nothing here may take the memory of the machine: a program gets 512 MB and ten seconds
static size_t taken;
void *t_alloc(size_t n) { taken += n; if (n > 1 << 29 || taken > 1 << 29) { puts("too much memory"); _exit(3); } return calloc(n ? n : 1, 1); }

// State of a run: 0 rsp, 8 rbx, 16 rbp, 24 r12..r15; results 64 general, 192 vectors; a failed check: 512 return address, 520 registers, 648 vectors
_Alignas(32) uint8_t area[2048];
int t_run(void *f);
void t_trapped(void); void s_print(void); void s_print_f64(void); void s_alloc(void); void s_out(void); void s_flush(void);

__asm__(
".text\n"
// Everything a function may change is ruined
".macro ruin first\n"
"  movabsq $0x55aa55aa1234abcd, %r11\n"
"  .if \\first\n  mov %r11, %rax\n  .endif\n"
"  mov %r11, %rcx\n  mov %r11, %rdx\n  mov %r11, %rsi\n  mov %r11, %rdi\n  mov %r11, %r8\n  mov %r11, %r9\n  mov %r11, %r10\n"
"  vmovq %r11, %xmm0\n  vpbroadcastq %xmm0, %ymm0\n"
"  .irp r, 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15\n  vmovdqa %ymm0, %ymm\\r\n  .endr\n"
"  vzeroupper\n  add %r11, %r11\n"
".endm\n"
".macro shim name, to, first\n"
".globl _\\name\n_\\name:\n"
"  push %rbp\n  mov %rsp, %rbp\n  test $15, %spl\n  jz 1f\n  ud2\n1: call _\\to\n  pop %rbp\n  ruin \\first\n  ret\n"
".endm\n"
"shim s_print, t_print, 1\n"
".globl _s_print_f64\n_s_print_f64:\n  push %rbp\n  mov %rsp, %rbp\n  vmovq %xmm0, %rdi\n  call _t_print_f64\n  pop %rbp\n  ruin 1\n  ret\n"
"shim s_alloc, t_alloc, 0\n"
"shim s_out, t_bytes, 1\n"
"shim s_flush, t_flush, 1\n"
".globl _t_run\n_t_run:\n"
"  lea _area(%rip), %rax\n"
"  mov %rsp, (%rax)\n  mov %rbx, 8(%rax)\n  mov %rbp, 16(%rax)\n  mov %r12, 24(%rax)\n  mov %r13, 32(%rax)\n  mov %r14, 40(%rax)\n  mov %r15, 48(%rax)\n"
"  mov %rdi, 56(%rax)\n"
"  mov $0x1111, %ebx\n  mov %rsp, %rbp\n  mov $0x1212, %r12d\n  mov $0x1313, %r13d\n  mov $0x1414, %r14d\n  mov $0x1515, %r15d\n"
"  sub $8, %rsp\n"                                          // aligned at the call
"  ruin 1\n"
"  call *56+_area(%rip)\n"
"  push %rax\n  lea _area(%rip), %rax\n  pop 64(%rax)\n"
"  mov %rdx, 72(%rax)\n  mov %rcx, 80(%rax)\n  mov %rsi, 88(%rax)\n  mov %rdi, 96(%rax)\n  mov %r8, 104(%rax)\n  mov %r9, 112(%rax)\n  mov %r10, 120(%rax)\n"
"  .irp r, 0,1,2,3,4,5,6,7\n  vmovups %xmm\\r, 192+16*\\r(%rax)\n  .endr\n"
"  mov $2, %ecx\n"
"  add $8, %rsp\n"
"  cmp (%rax), %rsp\n  jne 2f\n  cmp %rsp, %rbp\n  jne 2f\n"
"  cmp $0x1111, %rbx\n  jne 2f\n  cmp $0x1212, %r12\n  jne 2f\n  cmp $0x1313, %r13\n  jne 2f\n  cmp $0x1414, %r14\n  jne 2f\n  cmp $0x1515, %r15\n  jne 2f\n"
"  xor %ecx, %ecx\n"
"2: mov (%rax), %rsp\n  mov 8(%rax), %rbx\n  mov 16(%rax), %rbp\n  mov 24(%rax), %r12\n  mov 32(%rax), %r13\n  mov 40(%rax), %r14\n  mov 48(%rax), %r15\n"
"  mov %ecx, %eax\n  vzeroupper\n  ret\n"
".globl _t_trapped\n_t_trapped:\n"
"  push %rax\n  lea _area(%rip), %rax\n  pop 520(%rax)\n  pop 512(%rax)\n"
"  mov %rcx, 528(%rax)\n  mov %rdx, 536(%rax)\n  mov %rbx, 544(%rax)\n  mov %rsp, 552(%rax)\n  mov %rbp, 560(%rax)\n  mov %rsi, 568(%rax)\n  mov %rdi, 576(%rax)\n"
"  mov %r8, 584(%rax)\n  mov %r9, 592(%rax)\n  mov %r10, 600(%rax)\n  mov %r11, 608(%rax)\n  mov %r12, 616(%rax)\n  mov %r13, 624(%rax)\n  mov %r14, 632(%rax)\n  mov %r15, 640(%rax)\n"
"  .irp r, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15\n  vmovups %xmm\\r, 648+16*\\r(%rax)\n  .endr\n"
// The way to the caller: 1024 = by the word on the stack, 1032 = by the frame record
"  mov 552(%rax), %rsi\n  mov (%rsi), %rcx\n  movq $0, 1024(%rax)\n  cmp $0x100000, %rcx\n  jae 3f\n  and $-8, %rcx\n  lea (%rsi,%rcx), %rdx\n  cmp (%rax), %rdx\n  jae 3f\n  mov 8(%rsi,%rcx), %rdx\n  mov %rdx, 1024(%rax)\n"
"3: mov %rbp, %rcx\n  sub %rsi, %rcx\n  movq $0, 1032(%rax)\n  cmp $0x100000, %rcx\n  jae 4f\n  cmp (%rax), %rbp\n  jae 4f\n  mov 8(%rbp), %rdx\n  mov %rdx, 1032(%rax)\n"
"4: mov $1, %ecx\n  jmp 2b\n");

static void *find(const char *name) {
    static const struct { const char *name; void *at; } own[] = { { "rt_test_print", s_print }, { "rt_test_print_f64", s_print_f64 }, { "rt_test_alloc", s_alloc },
        { "rt_out", s_out }, { "rt_flush", s_flush }, { "rt_trapped", t_trapped } };
    for (size_t i = 0; i < sizeof own / sizeof *own; i++) if (!strcmp(own[i].name, name)) return own[i].at;
    return dlsym(RTLD_DEFAULT, name);
}

static void operand(const char *side, u64 code) {
    int kind = code & 255; i64 n = (i64)code >> 8; u64 x = 0;
    if (kind == 1 || kind == 2) memcpy(&x, area + 520 + 8 * n, 8); else if (kind == 5 || kind == 6) memcpy(&x, area + 648 + 16 * n, 8);
    if (kind == 1) printf("%s %lld\n", side, (long long)x); else if (kind == 2) printf("%s %d\n", side, (int)x); else if (kind == 3) printf("%s %lld\n", side, (long long)n);
    else if (kind == 5) printf("%s %016llx\n", side, (unsigned long long)x); else if (kind == 6) printf("%s %08x\n", side, (unsigned)x); else printf("%s unknown\n", side);
}

static uint8_t *loaded;
// Where a program has died: distance from the start of its code, and the bytes there
static void died(int sig, siginfo_t *info, void *at) {
    uint8_t *ip = (uint8_t *)((ucontext_t *)at)->uc_mcontext->__ss.__rip;
    t_flush();
    printf("signal %d at %td:", sig, ip - loaded);
    if (ip >= loaded && ip < loaded + (1 << 24)) for (int i = 0; i < 12; i++) printf(" %02x", ip[i]);
    puts(""); fflush(stdout); _exit(128 + sig);
}

struct part { const uint8_t *p; u64 n; };
static struct part part(void) { struct part s; s.n = word(); s.p = at; at += s.n; return s; }

// Reads one program, and runs it if `go`
static void program(int go, int operands) {
    u64 start = word(), nret = word(), types[16];
    for (u64 i = 0; i < nret; i++) types[i & 15] = word();
    struct part text = part(), ro = part(), data = part();
    u64 zero = word(), ntrap = word();
    const uint8_t *traps = at;
    at += 40 * ntrap;
    u64 nrel = word();
    uint8_t *mem = 0, *sect[5] = { 0 };
    u64 cells = 0;
    if (go) {
        u64 a = (text.n + 16 * nrel + 16383) & -16384, r = (ro.n + 16383) & -16384, d = (data.n + 16383) & -16384;
        mem = mmap(0, a + r + d + zero + 65536, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (mem == MAP_FAILED) { puts("no memory"); exit(3); }
        sect[1] = mem; sect[2] = mem + a; sect[3] = mem + a + r; sect[4] = mem + a + r + d;
        memcpy(sect[1], text.p, text.n); memcpy(sect[2], ro.p, ro.n); memcpy(sect[3], data.p, data.n);
        cells = (text.n + 15) & -16;
    }
    for (u64 i = 0; i < nrel; i++) {
        u64 s = word(), off = word(), kind = word(); i64 add = word(); u64 ts = word();
        uint8_t *to = 0; const char *name = "";
        if (ts) to = (uint8_t *)(uintptr_t)word(); else { struct part n = part(); name = (const char *)n.p; }
        if (!go) continue;
        if (ts) to = sect[ts] + (uintptr_t)to; else {
            to = find(name);
            if (!to) { printf("nobody defines %s\n", name); exit(3); }
            // jmp [rip + 2]; address: the address is the cell of the symbol as well
            uint8_t *stub = mem + cells; cells += 16;
            memcpy(stub, "\xff\x25\x02\x00\x00\x00\x0f\x0b", 8); memcpy(stub + 8, &to, 8);
            if (kind != 6) to = kind == 33 ? stub + 8 : stub;
        }
        uint8_t *here = sect[s] + off;
        if (kind == 6) { to += add; memcpy(here, &to, 8); }
        else if (kind == 1 || kind == 32 || kind == 33) { int32_t x = (int32_t)(to + add - (here + 4)); memcpy(here, &x, 4); }
        else { printf("relocation %llu\n", (unsigned long long)kind); exit(3); }
    }
    if (!go) return;
    mprotect(mem, sect[2] - mem, PROT_READ | PROT_EXEC);
    loaded = mem;
    static uint8_t other[65536];
    sigaltstack(&(stack_t){ .ss_sp = other, .ss_size = sizeof other }, 0);
    struct sigaction act = { .sa_sigaction = died, .sa_flags = SA_SIGINFO | SA_ONSTACK };
    sigaction(SIGILL, &act, 0); sigaction(SIGSEGV, &act, 0); sigaction(SIGBUS, &act, 0); sigaction(SIGTRAP, &act, 0); sigaction(SIGFPE, &act, 0);
    int how = t_run(mem + start);
    t_flush();
    if (how == 2) puts("a register was not kept");
    if (how == 1) {
        u64 ret; memcpy(&ret, area + 512, 8);
        for (u64 i = 0; i < ntrap; i++) {
            u64 row[5]; memcpy(row, traps + 40 * i, 40);
            if (row[0] != ret - (u64)mem) continue;
            printf("trap site %lld\n", (long long)row[1]);
            u64 from; memcpy(&from, area + (row[4] ? 1024 : 1032), 8);
            if (!(from > (u64)mem && from <= (u64)mem + text.n) && !(from > (u64)t_run && from < (u64)t_trapped)) puts("the caller is not found");
            if (operands) { operand("left", row[2]); operand("right", row[3]); }
        }
    }
    if (how == 0) {
        int nx = 0, nf = 0;
        for (u64 i = 0; i < nret; i++) {
            u64 x[2];
            if (types[i] <= 2) { memcpy(x, area + 64 + 8 * nx++, 8); printf("= %lld\n", types[i] == 1 ? (long long)(int)x[0] : (long long)x[0]); continue; }
            memcpy(x, area + 192 + 16 * nf++, 16);
            if (types[i] == 3) printf("= %08x\n", (unsigned)x[0]); else if (types[i] == 4) printf("= %016llx\n", (unsigned long long)x[0]);
            else printf("= %016llx%016llx\n", (unsigned long long)x[1], (unsigned long long)x[0]);
        }
    }
    fflush(stdout);
    _exit(how == 2 ? 2 : 0);
}

int main(int argc, char **argv) {
    FILE *f = argc > 1 ? fopen(argv[1], "rb") : 0;
    if (!f) { fputs("usage: loader PACK [--operands]\n", stderr); return 2; }
    fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f);
    uint8_t *all = malloc(n);
    if (fread(all, 1, n, f) != (size_t)n) return 2;
    int operands = argc > 2;
    at = all;
    while (at < all + n) {
        if (word() != 0x3436585253555221) { puts("not a pack"); return 2; }
        struct part name = part();
        printf("== %.*s\n", (int)name.n, name.p);
        if (word()) { struct part s = part(); printf("%.*sexit 2\n", (int)s.n, s.p); continue; }
        fflush(stdout);
        const uint8_t *here = at;
        pid_t p = fork();
        if (p == 0) { alarm(10); program(1, operands); }
        int st = 0;
        waitpid(p, &st, 0);
        if (WIFSIGNALED(st)) printf("signal %d\n", WTERMSIG(st));
        printf("exit %d\n", WIFSIGNALED(st) ? 128 + WTERMSIG(st) : WEXITSTATUS(st));
        at = here;
        program(0, 0);
    }
    return 0;
}
