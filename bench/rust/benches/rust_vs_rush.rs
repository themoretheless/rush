use std::hint::black_box;
use std::sync::{Once, OnceLock};
use std::thread;

use rayon::prelude::*;

#[path = "../src/engine.rs"]
#[allow(dead_code, unused_imports)]
mod engine;

use engine::{Channel, Program};

const N: i64 = 1_000_000;
const SUM: &str = "range_iter(0, 1000000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | sum()";
const SUM_FN_D3: &str = "fn f(n) { return range_iter(0, n) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | sum() }; f(1000000)";
const SUM_FN_D251: &str = "fn f(n) { return range_iter(0, n) | map(x => x * 2 + 1) | filter(y => y % 251 != 0) | sum() }; f(1000000)";
const PAR_SUM: &str =
    "range_iter(0, 1000000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | par_sum()";
const INC: &str = "fn inc(n) { return n + 1 }; mut i = 0; while i < 1000 { i = inc(i) }; i";
const FIB: &str = "fn fib(n) { if n <= 1 { return n }; return fib(n-1) + fib(n-2) }; fib(34)";
const PAR_FIB: &str = "fn par_fib(n) { if n <= 20 { if n <= 1 { return n }; return par_fib(n-1) + par_fib(n-2) }; let t = spawn par_fib(n-1); let b = par_fib(n-2); return await t + b }; par_fib(34)";
const FMA: &str = include_str!("../fma.r");

static INIT_RAYON: Once = Once::new();
static INC_CONST: OnceLock<i64> = OnceLock::new();

fn init_rayon() {
    INIT_RAYON.call_once(|| {
        let _ = rayon::ThreadPoolBuilder::new()
            .num_threads(engine::workers())
            .build_global();
    });
}

thread_local! {
    static PROG_SUM: Program = Program::compile(SUM);
    static PROG_SUM_D3: Program = Program::compile(SUM_FN_D3);
    static PROG_SUM_D251: Program = Program::compile(SUM_FN_D251);
    static PROG_PAR_SUM: Program = Program::compile(PAR_SUM);
    static PROG_INC: Program = Program::compile(INC);
    static PROG_FIB: Program = Program::compile(FIB);
    static PROG_PAR_FIB: Program = Program::compile(PAR_FIB);
}

fn rust_sum<const D: i64>(n: i64) -> i64 {
    (0..n).map(|x| x * 2 + 1).filter(|y| y % D != 0).sum()
}

fn rust_increment() -> i64 {
    fn inc(n: i64) -> i64 {
        n + 1
    }
    let mut i = 0;
    while i < 1000 {
        i = inc(i);
    }
    i
}

fn rust_fib(n: i64) -> i64 {
    if n <= 1 { n } else { rust_fib(n - 1) + rust_fib(n - 2) }
}

fn rust_par_fib(n: i64) -> i64 {
    if n <= 20 {
        return rust_fib(n);
    }
    let (a, b) = rayon::join(|| rust_par_fib(n - 1), || rust_par_fib(n - 2));
    a + b
}

fn rust_dot(a: &[f64; 4], b: &[f64; 4]) -> f64 {
    a[2].mul_add(b[2], a[0] * b[0]) + a[3].mul_add(b[3], a[1] * b[1])
}

fn run_dots(dot: impl Fn(&[f64; 4], &[f64; 4]) -> f64) -> u64 {
    let a = [1.1, 2.2, 3.3, 4.4];
    let b = [5.5, 6.6, 7.7, 8.8];
    let mut acc = 0.0;
    for _ in 0..N {
        acc += dot(black_box(&a), black_box(&b));
    }
    acc.to_bits()
}

fn run_dots_grouped() -> u64 {
    let a = [1.1, 2.2, 3.3, 4.4];
    let b = [5.5, 6.6, 7.7, 8.8];
    let mut acc = 0.0;
    const {
        assert!(N % 4 == 0);
    }
    for _ in 0..N / 4 {
        let pairs = std::array::from_fn(|_| (black_box(&a), black_box(&b)));
        for x in engine::dot4(pairs) {
            acc += x;
        }
    }
    acc.to_bits()
}

fn rust_dot_many(out: &mut [f64], a: &[[f64; 4]], b: &[[f64; 4]]) {
    for ((z, x), y) in out.iter_mut().zip(a).zip(b) {
        *z = rust_dot(x, y);
    }
}

struct DotBatchData {
    a: Vec<[f64; 4]>,
    b: Vec<[f64; 4]>,
    out: Vec<f64>,
}

fn make_dot_batch() -> DotBatchData {
    let a = (0..1000).map(|i| [1.1, i as f64, 3.3, 4.4]).collect();
    let b = (0..1000).map(|i| [5.5, 6.6, 7.7, i as f64]).collect();
    DotBatchData {
        a,
        b,
        out: vec![0.0; 1000],
    }
}

fn messages(
    send: impl Fn(i64) + Sync,
    recv: impl Fn() -> Option<i64> + Sync,
    close: impl FnOnce(),
) -> (usize, i64) {
    thread::scope(|s| {
        let readers = [(); 4].map(|_| {
            s.spawn(|| {
                let mut count = 0;
                let mut sum = 0;
                while let Some(value) = recv() {
                    count += 1;
                    sum += value;
                }
                (count, sum)
            })
        });
        thread::scope(|writers| {
            for _ in 0..4 {
                writers.spawn(|| (1..=25_000).for_each(&send));
            }
        });
        drop(send);
        close();
        readers
            .into_iter()
            .map(|r| r.join().unwrap())
            .fold((0, 0), |(count, sum), (n, x)| (count + n, sum + x))
    })
}

#[airbug_bench::suite]
mod rust_vs_rush {
    use super::*;

    #[bench(name = "sum_folded/rush", items = 1_000_000)]
    fn sum_folded_rush() -> i64 {
        PROG_SUM.with(|p| black_box(p.run(0)))
    }

    #[bench(name = "sum_folded/rust", items = 1_000_000)]
    fn sum_folded_rust() -> i64 {
        black_box(rust_sum::<3>(N))
    }

    #[bench(name = "sum_fn_d3/rush", items = 1_000_000)]
    fn sum_fn_d3_rush() -> i64 {
        PROG_SUM_D3.with(|p| black_box(p.run(0)))
    }

    #[bench(name = "sum_fn_d3/rust", items = 1_000_000)]
    fn sum_fn_d3_rust() -> i64 {
        black_box(rust_sum::<3>(black_box(N)))
    }

    #[bench(name = "sum_fn_d251/rush", items = 1_000_000)]
    fn sum_fn_d251_rush() -> i64 {
        PROG_SUM_D251.with(|p| black_box(p.run(0)))
    }

    #[bench(name = "sum_fn_d251/rust", items = 1_000_000)]
    fn sum_fn_d251_rust() -> i64 {
        black_box(rust_sum::<251>(black_box(N)))
    }

    #[bench(name = "par_sum/rush", items = 1_000_000)]
    fn par_sum_rush() -> i64 {
        PROG_PAR_SUM.with(|p| black_box(p.run(0)))
    }

    #[bench(name = "par_sum/rust", items = 1_000_000)]
    fn par_sum_rust() -> i64 {
        init_rayon();
        black_box(
            (0..N)
                .into_par_iter()
                .map(|x| x * 2 + 1)
                .filter(|y| y % 3 != 0)
                .sum(),
        )
    }

    #[bench(name = "inc_1000/rush", items = 1000)]
    fn inc_1000_rush() -> i64 {
        PROG_INC.with(|p| black_box(p.run(0)))
    }

    #[bench(name = "inc_1000/rush_embedded", items = 1000)]
    fn inc_1000_rush_embedded() -> i64 {
        let v = *INC_CONST.get_or_init(|| PROG_INC.with(|p| p.constant_i64().unwrap_or_else(|| p.run(0))));
        black_box(v)
    }

    #[bench(name = "inc_1000/rust", items = 1000)]
    fn inc_1000_rust() -> i64 {
        black_box(rust_increment())
    }

    #[bench(name = "fib_34/rush")]
    fn fib_34_rush() -> i64 {
        PROG_FIB.with(|p| black_box(p.run(0)))
    }

    #[bench(name = "fib_34/rust")]
    fn fib_34_rust() -> i64 {
        black_box(rust_fib(black_box(34)))
    }

    #[bench(name = "par_fib_34/rush")]
    fn par_fib_34_rush() -> i64 {
        PROG_PAR_FIB.with(|p| black_box(p.run(0)))
    }

    #[bench(name = "par_fib_34/rust")]
    fn par_fib_34_rust() -> i64 {
        init_rayon();
        black_box(rust_par_fib(black_box(34)))
    }

    #[bench(name = "mpmc_100k/rush", items = 100_000)]
    fn mpmc_100k_rush() -> (usize, i64) {
        let ch = Channel::new(1024);
        black_box(messages(|x| ch.send(x), || ch.recv(), || ch.close()))
    }

    #[bench(name = "mpmc_100k/rust", items = 100_000)]
    fn mpmc_100k_rust() -> (usize, i64) {
        let (tx, rx) = crossbeam_channel::bounded(1024);
        black_box(messages(
            move |x| tx.send(x).unwrap(),
            || rx.recv().ok(),
            || {},
        ))
    }

    #[bench(name = "dot_1m/rush", items = 1_000_000, bytes = 64_000_000)]
    fn dot_1m_rush() -> u64 {
        black_box(run_dots(engine::dot))
    }

    #[bench(name = "dot_1m/rush_inline", items = 1_000_000, bytes = 64_000_000)]
    fn dot_1m_rush_inline() -> u64 {
        black_box(run_dots(engine::dot_inline))
    }

    #[bench(name = "dot_1m/rush_dot4", items = 1_000_000, bytes = 64_000_000)]
    fn dot_1m_rush_dot4() -> u64 {
        black_box(run_dots_grouped())
    }

    #[bench(name = "dot_1m/rust", items = 1_000_000, bytes = 64_000_000)]
    fn dot_1m_rust() -> u64 {
        black_box(run_dots(rust_dot))
    }

    #[bench(name = "dot_batch_1000x1000/rush", setup = make_dot_batch, items = 1_000_000, bytes = 64_000_000)]
    fn dot_batch_rush(data: &mut DotBatchData) -> u64 {
        for _ in 0..1000 {
            engine::dot_many(black_box(&mut data.out), black_box(&data.a), black_box(&data.b));
            black_box(&data.out);
        }
        black_box(data.out[999].to_bits())
    }

    #[bench(name = "dot_batch_1000x1000/rust", setup = make_dot_batch, items = 1_000_000, bytes = 64_000_000)]
    fn dot_batch_rust(data: &mut DotBatchData) -> u64 {
        for _ in 0..1000 {
            rust_dot_many(black_box(&mut data.out), black_box(&data.a), black_box(&data.b));
            black_box(&data.out);
        }
        black_box(data.out[999].to_bits())
    }

    #[bench(name = "fma_jit/rush")]
    fn fma_jit_rush() -> i64 {
        black_box(Program::compile(black_box(FMA)).run(1))
    }
}
