// PTX 8.0 (8.4 for FP8) Tensor Core (WMMA / MMA) and FlashAttention-2 kernel emitters.
// Targets sm_80 (Ampere+: FP16, BF16, TF32, WMMA) and sm_89 (Ada/Hopper+: FP8 e4m3).
// Invoked directly via `rush kernel --tc <kind>` or from compiler/tests.

fn ptc_line(mut o: Bytes, text: str) {
    put_str(o, text)
    put(o, 10)
}

fn ptc_head(mut o: Bytes, target: str, version: str) {
    put_str(o, ".version ")
    ptc_line(o, version)
    put_str(o, ".target ")
    ptc_line(o, target)
    ptc_line(o, ".address_size 64")
    put(o, 10)
}

fn TC_F16() -> int { return 0 }
fn TC_BF16() -> int { return 1 }
fn TC_TF32() -> int { return 2 }
fn TC_FP8() -> int { return 3 }
fn TC_WMMA() -> int { return 4 }
fn TC_ATTENTION() -> int { return 5 }

// One warp per CTA. Shared rows are 32 bytes for every input type.
// A is [16,Ktile], B is transposed to [Ntile,Ktile]. Stage scalar
// elements with zero padding so all lanes reach every collective.
fn ptc_stage(mut o: Bytes, right: bool, att: bool, wide: bool, kind: int) {
    // r10 = flat index, r11 = global row (or B column), r12 = reduction index.
    ptc_line(o, "mov.u32 %r10, %lane;")
    if right {
        ptc_line(o, "L_B:")
    } else {
        ptc_line(o, "L_A:")
    }
    if kind == TC_TF32() {
        ptc_line(o, "shr.u32 %r11, %r10, 3;")
        ptc_line(o, "and.b32 %r12, %r10, 7;")
    } else if kind == TC_FP8() {
        ptc_line(o, "shr.u32 %r11, %r10, 5;")
        ptc_line(o, "and.b32 %r12, %r10, 31;")
    } else {
        ptc_line(o, "shr.u32 %r11, %r10, 4;")
        ptc_line(o, "and.b32 %r12, %r10, 15;")
    }
    if right {
        ptc_line(o, "add.u32 %r11, %r11, %col;")
        ptc_line(o, "setp.lt.u32 %p1, %r11, %N;")
        ptc_line(o, "mov.u32 %r13, tileB;")
        ptc_line(o, "mov.u64 %rd1, %B;")
    } else {
        ptc_line(o, "add.u32 %r11, %r11, %row;")
        ptc_line(o, "setp.lt.u32 %p1, %r11, %M;")
        ptc_line(o, "mov.u32 %r13, tileA;")
        ptc_line(o, "mov.u64 %rd1, %A;")
    }
    ptc_line(o, "add.u32 %r12, %r12, %kk;")
    ptc_line(o, "setp.lt.u32 %p2, %r12, %K;")
    ptc_line(o, "and.pred %p1, %p1, %p2;")
    if att {
        ptc_line(o, "mad.lo.u32 %r14, %r11, %H, %head;")
        ptc_line(o, "mad.lo.u32 %r14, %r14, %K, %r12;")
    } else if right {
        ptc_line(o, "mad.lo.u32 %r14, %r12, %N, %r11;")
    } else {
        ptc_line(o, "mad.lo.u32 %r14, %r11, %K, %r12;")
    }
    ptc_line(o, "mov.u32 %r15, 0;")
    if kind == TC_TF32() {
        ptc_line(o, "mad.wide.u32 %rd2, %r14, 4, %rd1;")
        ptc_line(o, "@%p1 ld.global.f32 %f9, [%rd2];")
        ptc_line(o, "@%p1 cvt.rna.tf32.f32 %r15, %f9;")
        ptc_line(o, "mad.lo.u32 %r16, %r10, 4, %r13;")
        ptc_line(o, "st.shared.b32 [%r16], %r15;")
        ptc_line(o, "add.u32 %r10, %r10, 32;")
        if right {
            ptc_line(o, "setp.lt.u32 %p3, %r10, 64;")
        } else {
            ptc_line(o, "setp.lt.u32 %p3, %r10, 128;")
        }
    } else if kind == TC_FP8() {
        ptc_line(o, "mad.wide.u32 %rd2, %r14, 1, %rd1;")
        ptc_line(o, "@%p1 ld.global.u8 %r15, [%rd2];")
        ptc_line(o, "add.u32 %r16, %r10, %r13;")
        ptc_line(o, "st.shared.u8 [%r16], %r15;")
        ptc_line(o, "add.u32 %r10, %r10, 32;")
        if right {
            ptc_line(o, "setp.lt.u32 %p3, %r10, 256;")
        } else {
            ptc_line(o, "setp.lt.u32 %p3, %r10, 512;")
        }
    } else {
        ptc_line(o, "mad.wide.u32 %rd2, %r14, 2, %rd1;")
        ptc_line(o, "@%p1 ld.global.u16 %r15, [%rd2];")
        ptc_line(o, "mad.lo.u32 %r16, %r10, 2, %r13;")
        ptc_line(o, "st.shared.u16 [%r16], %r15;")
        ptc_line(o, "add.u32 %r10, %r10, 32;")
        if right && !wide {
            ptc_line(o, "setp.lt.u32 %p3, %r10, 128;")
        } else {
            ptc_line(o, "setp.lt.u32 %p3, %r10, 256;")
        }
    }
    if right {
        ptc_line(o, "@%p3 bra L_B;")
    } else {
        ptc_line(o, "@%p3 bra L_A;")
    }
}

fn ptc_product(mut o: Bytes, kind: int, att: bool) {
    let wide = kind == TC_WMMA()
    ptc_line(o, "mov.f32 %f0, 0f00000000;")
    ptc_line(o, "mov.f32 %f1, 0f00000000;")
    ptc_line(o, "mov.f32 %f2, 0f00000000;")
    ptc_line(o, "mov.f32 %f3, 0f00000000;")
    if wide {
        ptc_line(o, "mov.f32 %f4, 0f00000000;")
        ptc_line(o, "mov.f32 %f5, 0f00000000;")
        ptc_line(o, "mov.f32 %f6, 0f00000000;")
        ptc_line(o, "mov.f32 %f7, 0f00000000;")
    }
    ptc_line(o, "mov.u32 %kk, 0;")
    ptc_line(o, "L_K:")
    ptc_line(o, "setp.ge.u32 %p0, %kk, %K;")
    ptc_line(o, "@%p0 bra L_C;")
    ptc_stage(o, false, att, wide, kind)
    ptc_stage(o, true, att, wide, kind)
    ptc_line(o, "bar.sync 0;")
    ptc_line(o, "mov.u32 %r1, tileA;")
    ptc_line(o, "mov.u32 %r2, tileB;")
    if wide {
        ptc_line(o, "wmma.load.a.sync.aligned.row.m16n16k16.shared.f16 {%a0,%a1,%a2,%a3,%a4,%a5,%a6,%a7}, [%r1], 16;")
        ptc_line(o, "wmma.load.b.sync.aligned.col.m16n16k16.shared.f16 {%b0,%b1,%b2,%b3,%b4,%b5,%b6,%b7}, [%r2], 16;")
        ptc_line(o, "wmma.mma.sync.aligned.row.col.m16n16k16.f32.f32 {%f0,%f1,%f2,%f3,%f4,%f5,%f6,%f7}, {%a0,%a1,%a2,%a3,%a4,%a5,%a6,%a7}, {%b0,%b1,%b2,%b3,%b4,%b5,%b6,%b7}, {%f0,%f1,%f2,%f3,%f4,%f5,%f6,%f7};")
    } else {
        // Four 8x16-byte quadrants in K-major, then row-major order.
        ptc_line(o, "and.b32 %r3, %lane, 15;")
        ptc_line(o, "mad.lo.u32 %r1, %r3, 32, %r1;")
        ptc_line(o, "and.b32 %r4, %lane, 16;")
        ptc_line(o, "add.u32 %r1, %r1, %r4;")
        ptc_line(o, "and.b32 %r3, %lane, 7;")
        ptc_line(o, "mad.lo.u32 %r2, %r3, 32, %r2;")
        ptc_line(o, "and.b32 %r4, %lane, 8;")
        ptc_line(o, "mad.lo.u32 %r2, %r4, 2, %r2;")
        ptc_line(o, "ldmatrix.sync.aligned.m8n8.x4.shared.b16 {%a0,%a1,%a2,%a3}, [%r1];")
        ptc_line(o, "ldmatrix.sync.aligned.m8n8.x2.shared.b16 {%b0,%b1}, [%r2];")
        if kind == TC_F16() {
            ptc_line(o, "mma.sync.aligned.m16n8k16.row.col.f32.f16.f16.f32 {%f0,%f1,%f2,%f3}, {%a0,%a1,%a2,%a3}, {%b0,%b1}, {%f0,%f1,%f2,%f3};")
        } else if kind == TC_BF16() {
            ptc_line(o, "mma.sync.aligned.m16n8k16.row.col.f32.bf16.bf16.f32 {%f0,%f1,%f2,%f3}, {%a0,%a1,%a2,%a3}, {%b0,%b1}, {%f0,%f1,%f2,%f3};")
        } else if kind == TC_TF32() {
            ptc_line(o, "mma.sync.aligned.m16n8k8.row.col.f32.tf32.tf32.f32 {%f0,%f1,%f2,%f3}, {%a0,%a1,%a2,%a3}, {%b0,%b1}, {%f0,%f1,%f2,%f3};")
        } else {
            ptc_line(o, "mma.sync.aligned.m16n8k32.row.col.f32.e4m3.e4m3.f32 {%f0,%f1,%f2,%f3}, {%a0,%a1,%a2,%a3}, {%b0,%b1}, {%f0,%f1,%f2,%f3};")
        }
    }
    ptc_line(o, "bar.sync 0;")
    if kind == TC_TF32() {
        ptc_line(o, "add.u32 %kk, %kk, 8;")
    } else if kind == TC_FP8() {
        ptc_line(o, "add.u32 %kk, %kk, 32;")
    } else {
        ptc_line(o, "add.u32 %kk, %kk, 16;")
    }
    ptc_line(o, "bra L_K;")
    ptc_line(o, "L_C:")
    ptc_line(o, "mov.u32 %r1, tileC;")
    if wide {
        ptc_line(o, "cvt.u64.u32 %rd3, %r1;")
        ptc_line(o, "cvta.shared.u64 %rd3, %rd3;")
        ptc_line(o, "wmma.store.d.sync.aligned.row.m16n16k16.f32 [%rd3], {%f0,%f1,%f2,%f3,%f4,%f5,%f6,%f7}, 16;")
    } else {
        ptc_line(o, "shr.u32 %r2, %lane, 2;")
        ptc_line(o, "and.b32 %r3, %lane, 3;")
        ptc_line(o, "mad.lo.u32 %r1, %r2, 32, %r1;")
        ptc_line(o, "mad.lo.u32 %r1, %r3, 8, %r1;")
        ptc_line(o, "st.shared.v2.f32 [%r1], {%f0,%f1};")
        ptc_line(o, "st.shared.v2.f32 [%r1+256], {%f2,%f3};")
    }
    ptc_line(o, "bar.sync 0;")
}

// C = A B, dense row-major. Use the same guarded scatter for WMMA
// (opaque fragment layout) and MMA, including partial M and N tiles.
fn ptc_scatter(mut o: Bytes, wide: bool) {
    ptc_line(o, "mov.u32 %r1, tileC;")
    ptc_line(o, "mov.u32 %r2, %lane;")
    ptc_line(o, "L_write:")
    if wide {
        ptc_line(o, "shr.u32 %r3, %r2, 4;")
        ptc_line(o, "and.b32 %r4, %r2, 15;")
    } else {
        ptc_line(o, "shr.u32 %r3, %r2, 3;")
        ptc_line(o, "and.b32 %r4, %r2, 7;")
    }
    ptc_line(o, "add.u32 %r3, %r3, %row;")
    ptc_line(o, "add.u32 %r4, %r4, %col;")
    ptc_line(o, "setp.lt.u32 %p1, %r3, %M;")
    ptc_line(o, "setp.lt.u32 %p2, %r4, %N;")
    ptc_line(o, "and.pred %p1, %p1, %p2;")
    ptc_line(o, "mad.lo.u32 %r5, %r3, %N, %r4;")
    ptc_line(o, "mad.wide.u32 %rd1, %r5, 4, %C;")
    ptc_line(o, "mad.lo.u32 %r6, %r2, 4, %r1;")
    ptc_line(o, "ld.shared.f32 %f0, [%r6];")
    ptc_line(o, "@%p1 st.global.f32 [%rd1], %f0;")
    ptc_line(o, "add.u32 %r2, %r2, 32;")
    if wide {
        ptc_line(o, "setp.lt.u32 %p0, %r2, 256;")
    } else {
        ptc_line(o, "setp.lt.u32 %p0, %r2, 128;")
    }
    ptc_line(o, "@%p0 bra L_write;")
}

fn ptc_value(mut o: Bytes, peer: bool) {
    ptc_line(o, "mad.lo.u32 %r6, %r3, %H, %head;")
    ptc_line(o, "mad.lo.u32 %r6, %r6, %K, %d;")
    ptc_line(o, "mad.wide.u32 %rd1, %r6, 2, %V;")
    ptc_line(o, "mov.u16 %h0, 0;")
    ptc_line(o, "@%p3 ld.global.u16 %h0, [%rd1];")
    ptc_line(o, "cvt.f32.f16 %f7, %h0;")
    if peer {
        ptc_line(o, "fma.rn.f32 %acc, %f5, %f7, %acc;")
    } else {
        ptc_line(o, "fma.rn.f32 %acc, %f4, %f7, %acc;")
    }
}

// A pair of lanes handles one query and two output channels. Both lanes
// share the online max and denominator. Each reads one key score and
// exchanges weights with its neighbour to update its own V accumulator.
fn ptc_attention(mut o: Bytes) {
    ptc_line(o, "ld.param.u64 %A, [p_Q];")
    ptc_line(o, "ld.param.u64 %B, [p_K];")
    ptc_line(o, "ld.param.u64 %V, [p_V];")
    ptc_line(o, "ld.param.u64 %C, [p_O];")
    ptc_line(o, "ld.param.u64 %L, [p_LSE];")
    ptc_line(o, "ld.param.u32 %M, [p_T];")
    ptc_line(o, "mov.u32 %N, %M;")
    ptc_line(o, "ld.param.u32 %H, [p_H];")
    ptc_line(o, "ld.param.u32 %K, [p_D];")
    ptc_line(o, "ld.param.f32 %scale, [p_scale];")
    ptc_line(o, "ld.param.u32 %causal, [p_causal];")
    ptc_line(o, "mov.u32 %head, %ctaid.z;")
    ptc_line(o, "setp.ge.u32 %p0, %head, %H;")
    ptc_line(o, "@%p0 ret;")
    ptc_line(o, "shr.u32 %q, %lane, 1;")
    ptc_line(o, "add.u32 %q, %q, %row;")
    ptc_line(o, "and.b32 %side, %lane, 1;")
    ptc_line(o, "mov.u32 %d, %ctaid.x;")
    ptc_line(o, "mad.lo.u32 %d, %d, 2, %side;")
    ptc_line(o, "setp.lt.u32 %valid, %d, %K;")
    ptc_line(o, "setp.ne.u32 %mask, %causal, 0;")
    ptc_line(o, "mov.f32 %maxv, 0fFF800000;")
    ptc_line(o, "mov.f32 %sum, 0f00000000;")
    ptc_line(o, "mov.f32 %acc, 0f00000000;")
    ptc_line(o, "mov.u32 %col, 0;")
    ptc_line(o, "L_keys:")
    ptc_line(o, "setp.ge.u32 %p0, %col, %M;")
    ptc_line(o, "@%p0 bra L_out;")
    ptc_product(o, TC_F16(), true)
    ptc_line(o, "mov.u32 %r1, tileC;")
    // The pair starts at row * 32 bytes, with adjacent key scores.
    ptc_line(o, "shr.u32 %r2, %lane, 1;")
    ptc_line(o, "mad.lo.u32 %r1, %r2, 32, %r1;")
    ptc_line(o, "mad.lo.u32 %r1, %side, 4, %r1;")
    ptc_line(o, "mov.u32 %r2, 0;")
    ptc_line(o, "L_pair:")
    ptc_line(o, "add.u32 %r3, %col, %r2;")
    ptc_line(o, "add.u32 %r3, %r3, %side;")
    ptc_line(o, "setp.lt.u32 %p1, %r3, %M;")
    ptc_line(o, "setp.gt.u32 %p2, %r3, %q;")
    ptc_line(o, "and.pred %p2, %p2, %mask;")
    ptc_line(o, "not.pred %p2, %p2;")
    ptc_line(o, "and.pred %p1, %p1, %p2;")
    ptc_line(o, "ld.shared.f32 %f0, [%r1];")
    ptc_line(o, "mul.rn.f32 %f0, %f0, %scale;")
    ptc_line(o, "@!%p1 mov.f32 %f0, 0fFF800000;")
    ptc_line(o, "shfl.sync.bfly.b32 %f1, %f0, 1, 31, 0xffffffff;")
    ptc_line(o, "max.f32 %f2, %f0, %f1;")
    ptc_line(o, "max.f32 %f2, %f2, %maxv;")
    ptc_line(o, "sub.rn.f32 %f3, %maxv, %f2;")
    ptc_line(o, "sub.rn.f32 %f4, %f0, %f2;")
    ptc_line(o, "mul.rn.f32 %f3, %f3, 0f3FB8AA3B;")
    ptc_line(o, "mul.rn.f32 %f4, %f4, 0f3FB8AA3B;")
    ptc_line(o, "ex2.approx.f32 %f3, %f3;")
    ptc_line(o, "ex2.approx.f32 %f4, %f4;")
    ptc_line(o, "shfl.sync.bfly.b32 %f5, %f4, 1, 31, 0xffffffff;")
    ptc_line(o, "add.rn.f32 %f6, %f4, %f5;")
    ptc_line(o, "fma.rn.f32 %sum, %sum, %f3, %f6;")
    ptc_line(o, "mul.rn.f32 %acc, %acc, %f3;")
    ptc_line(o, "mov.f32 %maxv, %f2;")
    ptc_line(o, "and.pred %p3, %p1, %valid;")
    ptc_line(o, "selp.u32 %r4, 1, 0, %p1;")
    ptc_value(o, false)
    ptc_line(o, "xor.b32 %r3, %r3, 1;")
    ptc_line(o, "shfl.sync.bfly.b32 %r4, %r4, 1, 31, 0xffffffff;")
    ptc_line(o, "setp.ne.u32 %p3, %r4, 0;")
    ptc_line(o, "and.pred %p3, %p3, %valid;")
    ptc_value(o, true)
    ptc_line(o, "add.u32 %r1, %r1, 8;")
    ptc_line(o, "add.u32 %r2, %r2, 2;")
    ptc_line(o, "setp.lt.u32 %p0, %r2, 8;")
    ptc_line(o, "@%p0 bra L_pair;")
    ptc_line(o, "bar.sync 0;")
    ptc_line(o, "add.u32 %col, %col, 8;")
    ptc_line(o, "bra L_keys;")
    ptc_line(o, "L_out:")
    ptc_line(o, "setp.lt.u32 %p1, %q, %M;")
    ptc_line(o, "and.pred %p1, %p1, %valid;")
    ptc_line(o, "mad.lo.u32 %r1, %q, %H, %head;")
    ptc_line(o, "mad.lo.u32 %r2, %r1, %K, %d;")
    ptc_line(o, "mad.wide.u32 %rd1, %r2, 4, %C;")
    ptc_line(o, "div.rn.f32 %f0, %acc, %sum;")
    ptc_line(o, "@%p1 st.global.f32 [%rd1], %f0;")
    ptc_line(o, "setp.eq.u32 %p2, %d, 0;")
    ptc_line(o, "and.pred %p1, %p1, %p2;")
    ptc_line(o, "lg2.approx.f32 %f0, %sum;")
    ptc_line(o, "fma.rn.f32 %f1, %f0, 0f3F317218, %maxv;")
    ptc_line(o, "mad.wide.u32 %rd2, %r1, 4, %L;")
    ptc_line(o, "@%p1 st.global.f32 [%rd2], %f1;")
}

fn ptc_kernel(mut o: Bytes, name: str, kind: int) {
    let att = kind == TC_ATTENTION()
    if kind == TC_FP8() { ptc_head(o, "sm_89", "8.4") } else { ptc_head(o, "sm_80", "8.0") }
    put_str(o, ".visible .entry ")
    put_str(o, name)
    ptc_line(o, "(")
    if att {
        ptc_line(o, ".param .u64 p_Q, .param .u64 p_K, .param .u64 p_V,")
        ptc_line(o, ".param .u64 p_O, .param .u64 p_LSE,")
        ptc_line(o, ".param .u32 p_T, .param .u32 p_H, .param .u32 p_D,")
        ptc_line(o, ".param .f32 p_scale, .param .u32 p_causal")
    } else {
        ptc_line(o, ".param .u64 p_A, .param .u64 p_B, .param .u64 p_C,")
        ptc_line(o, ".param .u32 p_M, .param .u32 p_N, .param .u32 p_K")
    }
    ptc_line(o, ") {")
    ptc_line(o, ".shared .align 32 .b8 tileA[512];")
    ptc_line(o, ".shared .align 32 .b8 tileB[512];")
    ptc_line(o, ".shared .align 32 .b8 tileC[1024];")
    ptc_line(o, ".reg .b32 %a<8>, %b<8>, %r<17>;")
    ptc_line(o, ".reg .b64 %rd<4>, %A, %B, %C;")
    ptc_line(o, ".reg .u32 %M, %N, %K, %lane, %kk, %row, %col;")
    ptc_line(o, ".reg .pred %p<4>;")
    ptc_line(o, ".reg .f32 %f<10>;")
    if att {
        ptc_line(o, ".reg .u32 %H, %head, %q, %d, %side, %causal;")
        ptc_line(o, ".reg .b64 %V, %L;")
        ptc_line(o, ".reg .b16 %h0;")
        ptc_line(o, ".reg .pred %mask, %valid;")
        ptc_line(o, ".reg .f32 %scale, %sum, %acc, %maxv;")
    }
    ptc_line(o, "mov.u32 %lane, %tid.x;")
    ptc_line(o, "mov.u32 %row, %ctaid.y;")
    ptc_line(o, "shl.b32 %row, %row, 4;")
    if att {
        ptc_attention(o)
    } else {
        ptc_line(o, "ld.param.u64 %A, [p_A];")
        ptc_line(o, "ld.param.u64 %B, [p_B];")
        ptc_line(o, "ld.param.u64 %C, [p_C];")
        ptc_line(o, "ld.param.u32 %M, [p_M];")
        ptc_line(o, "ld.param.u32 %N, [p_N];")
        ptc_line(o, "ld.param.u32 %K, [p_K];")
        ptc_line(o, "mov.u32 %col, %ctaid.x;")
        if kind == TC_WMMA() {
            ptc_line(o, "shl.b32 %col, %col, 4;")
        } else {
            ptc_line(o, "shl.b32 %col, %col, 3;")
        }
        ptc_product(o, kind, false)
        ptc_scatter(o, kind == TC_WMMA())
    }
    ptc_line(o, "ret;")
    ptc_line(o, "}")
}

fn ptx_tc_emit(mut o: Bytes, kind: str) -> bool {
    if same_str(kind, "mma_f16") { ptc_kernel(o, "rush_tc_gemm_mma_f16", TC_F16()) ; return true }
    if same_str(kind, "mma_bf16") { ptc_kernel(o, "rush_tc_gemm_mma_bf16", TC_BF16()) ; return true }
    if same_str(kind, "mma_tf32") { ptc_kernel(o, "rush_tc_gemm_mma_tf32", TC_TF32()) ; return true }
    if same_str(kind, "mma_fp8") { ptc_kernel(o, "rush_tc_gemm_mma_fp8", TC_FP8()) ; return true }
    if same_str(kind, "wmma_f16") { ptc_kernel(o, "rush_tc_gemm_wmma_f16", TC_WMMA()) ; return true }
    if same_str(kind, "flash_attn_f16") { ptc_kernel(o, "rush_tc_flash_attn_f16", TC_ATTENTION()) ; return true }
    return false
}
