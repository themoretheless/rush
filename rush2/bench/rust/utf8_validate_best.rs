// Table lookup validation of 16 bytes at a time (Keiser and Lemire, "Validating UTF-8 in less than
// one instruction per byte") with NEON intrinsics: what the simdutf8 crate does.
// args: seed chars reps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

/// Upper 31 bits of a 64-bit linear congruential generator, the same in every implementation.
struct Rng(u64);
impl Rng {
    fn next(&mut self) -> i64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 33) as i64
    }
}

use std::arch::aarch64::*;

/// Runs of 1..=16 characters from one script; half of the runs are ASCII.
fn text(rng: &mut Rng, chars: usize) -> Vec<u8> {
    let mut out = String::from(" ");
    let mut left = 0;
    let mut script = 0;
    for _ in 0..chars {
        if left == 0 {
            left = 1 + (rng.next() & 15);
            script = rng.next() & 7;
        }
        left -= 1;
        let x = rng.next() as u32;
        let c = match script {
            0..=3 => 0x20 + x % 95,
            4 | 5 => 0x410 + x % 64,
            6 => 0x4e00 + x % 0x5000,
            _ => 0x1f600 + x % 64,
        };
        out.push(char::from_u32(c).expect("scalar"));
    }
    out.into_bytes()
}

const TOO_SHORT: u8 = 1 << 0;
const TOO_LONG: u8 = 1 << 1;
const OVERLONG_3: u8 = 1 << 2;
const TOO_LARGE: u8 = 1 << 3;
const SURROGATE: u8 = 1 << 4;
const OVERLONG_2: u8 = 1 << 5;
const TOO_LARGE_1000: u8 = 1 << 6;
const OVERLONG_4: u8 = 1 << 6;
const TWO_CONTS: u8 = 1 << 7;
const CARRY: u8 = TOO_SHORT | TOO_LONG | TWO_CONTS;

const FIRST_HIGH: [u8; 16] = [
    TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG, TOO_LONG,
    TWO_CONTS, TWO_CONTS, TWO_CONTS, TWO_CONTS,
    TOO_SHORT | OVERLONG_2,
    TOO_SHORT,
    TOO_SHORT | OVERLONG_3 | SURROGATE,
    TOO_SHORT | TOO_LARGE | TOO_LARGE_1000 | OVERLONG_4,
];
const FIRST_LOW: [u8; 16] = [
    CARRY | OVERLONG_3 | OVERLONG_2 | OVERLONG_4,
    CARRY | OVERLONG_2,
    CARRY,
    CARRY,
    CARRY | TOO_LARGE,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000 | SURROGATE,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
    CARRY | TOO_LARGE | TOO_LARGE_1000,
];
const SECOND_HIGH: [u8; 16] = [
    TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT,
    TOO_LONG | OVERLONG_2 | TWO_CONTS | OVERLONG_3 | TOO_LARGE_1000 | OVERLONG_4,
    TOO_LONG | OVERLONG_2 | TWO_CONTS | OVERLONG_3 | TOO_LARGE,
    TOO_LONG | OVERLONG_2 | TWO_CONTS | SURROGATE | TOO_LARGE,
    TOO_LONG | OVERLONG_2 | TWO_CONTS | SURROGATE | TOO_LARGE,
    TOO_SHORT, TOO_SHORT, TOO_SHORT, TOO_SHORT,
];

#[target_feature(enable = "neon")]
fn load(b: &[u8; 16]) -> uint8x16_t {
    // SAFETY: the reference covers sixteen readable bytes
    unsafe { vld1q_u8(b.as_ptr()) }
}

struct Checker {
    first_high: uint8x16_t,
    first_low: uint8x16_t,
    second_high: uint8x16_t,
    error: uint8x16_t,
    previous: uint8x16_t,
}

impl Checker {
    #[target_feature(enable = "neon")]
    fn push(&mut self, input: uint8x16_t) {
        let low = vdupq_n_u8(0x0f);
        let one = vextq_u8::<15>(self.previous, input);
        let two = vextq_u8::<14>(self.previous, input);
        let three = vextq_u8::<13>(self.previous, input);
        let special = vandq_u8(
            vandq_u8(
                vqtbl1q_u8(self.first_high, vshrq_n_u8::<4>(one)),
                vqtbl1q_u8(self.first_low, vandq_u8(one, low)),
            ),
            vqtbl1q_u8(self.second_high, vshrq_n_u8::<4>(input)),
        );
        // Bit 7 must be set exactly where the third or fourth byte of a sequence belongs.
        let third = vcgeq_u8(two, vdupq_n_u8(0xe0));
        let fourth = vcgeq_u8(three, vdupq_n_u8(0xf0));
        let expected = vandq_u8(vorrq_u8(third, fourth), vdupq_n_u8(0x80));
        self.error = vorrq_u8(self.error, veorq_u8(special, expected));
        self.previous = input;
    }
}

#[target_feature(enable = "neon")]
#[inline(never)]
fn valid(data: &[u8]) -> bool {
    let zero = vdupq_n_u8(0);
    let mut c = Checker {
        first_high: load(&FIRST_HIGH),
        first_low: load(&FIRST_LOW),
        second_high: load(&SECOND_HIGH),
        error: zero,
        previous: zero,
    };
    let (blocks, tail) = data.as_chunks::<64>();
    for b in blocks {
        let (rows, _) = b.as_chunks::<16>();
        let v = [load(&rows[0]), load(&rows[1]), load(&rows[2]), load(&rows[3])];
        let any = vorrq_u8(vorrq_u8(v[0], v[1]), vorrq_u8(v[2], v[3]));
        if vmaxvq_u8(any) < 0x80 && vmaxvq_u8(vextq_u8::<13>(c.previous, zero)) < 0xc0 {
            // Sixty-four ASCII bytes after a finished sequence
            c.previous = v[3];
            continue;
        }
        v.into_iter().for_each(|v| c.push(v));
    }
    let mut last = [0u8; 80];
    last[..tail.len()].copy_from_slice(tail);
    for row in last.as_chunks::<16>().0 {
        c.push(load(row));
    }
    vmaxvq_u8(c.error) == 0
}

fn main() {
    let (seed, chars, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut data = text(&mut rng, chars);
    let mut h = data.len() as i64;
    for bad in [&b"\xc0\x80"[..], b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\xe4\xb8", b"a\x80"] {
        // SAFETY: every aarch64 target of this suite has NEON
        assert!(!unsafe { valid(bad) });
    }
    for _ in 0..reps {
        // SAFETY: as above
        h = h.wrapping_mul(31).wrapping_add(i64::from(unsafe { valid(&data) }));
        data[0] = 32 + (h & 63) as u8;
    }
    println!("{h}");
}
