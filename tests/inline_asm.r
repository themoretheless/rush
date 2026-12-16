// Pure-Rush inline asm() test (returns 1337 on pass)
let a = asm("mov x0, #42")
let b = asm("add x0, x0, #8; nop; dmb ish", a)
let c = asm("add x0, x0, x1", b, 10)
let d = asm("lsl x0, x0, #2; .word 0x91000400", c)
let lz = asm("clz x0, x0", 1)
let t = asm("cntvct")
let ok = (d == 241) && (lz == 63) && (t > 0)
if ok { 1337 } else { 0 }
