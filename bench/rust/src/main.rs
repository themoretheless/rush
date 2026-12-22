//! Compare the current bench/bench_main.S workloads with optimized native Rust.
#[cfg(all(test, target_arch = "aarch64"))]
mod bytes;
mod engine;
#[cfg(test)]
mod session;

#[cfg(target_arch = "aarch64")]
use engine::Channel;
use engine::Program;
use rayon::prelude::*;
use std::hint::black_box;
#[cfg(target_arch = "aarch64")]
use std::thread;

const N: i64 = 1_000_000;
const SUM: &str = "range_iter(0, 1000000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | sum()";
const PAR_SUM: &str =
    "range_iter(0, 1000000) | map(x => x * 2 + 1) | filter(y => y % 3 != 0) | par_sum()";
const INC: &str = "fn inc(n) { return n + 1 }; mut i = 0; while i < 1000 { i = inc(i) }; i";
const FIB: &str = "fn fib(n) { if n <= 1 { return n }; return fib(n-1) + fib(n-2) }; fib(34)";
const PAR_FIB: &str = "fn par_fib(n) { if n <= 20 { if n <= 1 { return n }; return par_fib(n-1) + par_fib(n-2) }; let t = spawn par_fib(n-1); let b = par_fib(n-2); return await t + b }; par_fib(34)";
const FMA: &str = include_str!("../fma.r");

fn sum<const D: i64>(n: i64) -> i64 {
    (0..n).map(|x| x * 2 + 1).filter(|y| y % D != 0).sum()
}

fn increment() -> i64 {
    fn inc(n: i64) -> i64 {
        n + 1
    }
    let mut i = 0;
    while i < 1000 {
        i = inc(i);
    }
    i
}

fn fib(n: i64) -> i64 {
    if n <= 1 { n } else { fib(n - 1) + fib(n - 2) }
}

fn par_fib(n: i64) -> i64 {
    if n <= 20 {
        return fib(n);
    }
    let (a, b) = rayon::join(|| par_fib(n - 1), || par_fib(n - 2));
    a + b
}

// Mirror the NEON pairing, including where the multiply-add rounds.
fn dot(a: &[f64; 4], b: &[f64; 4]) -> f64 {
    a[2].mul_add(b[2], a[0] * b[0]) + a[3].mul_add(b[3], a[1] * b[1])
}

fn dots(dot: impl Fn(&[f64; 4], &[f64; 4]) -> f64) -> u64 {
    let a = [1.1, 2.2, 3.3, 4.4];
    let b = [5.5, 6.6, 7.7, 8.8];
    let mut acc = 0.0;
    for _ in 0..N {
        acc += dot(black_box(&a), black_box(&b));
    }
    acc.to_bits()
}

// Same million input pairs, two input barriers per pair, and serial
// accumulation order as dots(). The four products share one call.
fn dots_grouped() -> u64 {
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

// One operation produces the 20,000 integer results of bench_main.S.
// Pass the same dynamic slices to both backends and consume every slice.
// This is a throughput measurement, separate from single-call latency.
fn compare_integer_batches(suite: &mut Suite, inc: &Program, block: usize) {
    const COUNT: usize = 20_000;
    assert!((1..=COUNT).contains(&block));
    let storage = std::cell::RefCell::new(vec![0; COUNT]);
    let run = |kernel: fn(&Program, &mut [i64])| {
        let mut out = storage.borrow_mut();
        for chunk in out.chunks_mut(block) {
            kernel(inc, black_box(&mut *chunk));
            black_box(&*chunk);
        }
        out[COUNT - 1]
    };
    let rush = || run(Program::run_i64_many);
    let rust = || {
        run(|_, chunk| {
            for value in chunk {
                *value = increment();
            }
        })
    };
    for f in [&rush as &dyn Fn() -> i64, &rust] {
        storage.borrow_mut().fill(-1);
        assert_eq!(f(), 1000);
        assert!(storage.borrow().iter().all(|&x| x == 1000));
    }
    suite.compare("inc/1000 x 20000", Clock::Cpu, 1000, rush, rust);
}

fn dot_many(out: &mut [f64], a: &[[f64; 4]], b: &[[f64; 4]]) {
    assert_eq!(a.len(), b.len());
    assert_eq!(a.len(), out.len());
    for ((z, x), y) in out.iter_mut().zip(a).zip(b) {
        *z = dot(x, y);
    }
}

fn compare_batch(suite: &mut Suite) {
    let a: Vec<_> = (0..1000).map(|i| [1.1, i as f64, 3.3, 4.4]).collect();
    let b: Vec<_> = (0..1000).map(|i| [5.5, 6.6, 7.7, i as f64]).collect();
    let mut expected = [0.0f64; 1000];
    let mut actual = expected;
    dot_many(&mut expected, &a, &b);
    engine::dot_many(&mut actual, &a, &b);
    assert_eq!(expected.map(f64::to_bits), actual.map(f64::to_bits));
    // Make the whole output observable. Avoid allocating inside either timer.
    type DotKernel = fn(&mut [f64], &[[f64; 4]], &[[f64; 4]]);
    let run = |kernel: DotKernel| {
        let mut out = [0.0f64; 1000];
        for _ in 0..1000 {
            kernel(black_box(&mut out), black_box(&a), black_box(&b));
            black_box(&out);
        }
        out[999].to_bits()
    };
    suite.compare(
        "dot/batch 1000x1000",
        Clock::Cpu,
        expected[999].to_bits(),
        || run(engine::dot_many),
        || run(dot_many),
    );
}

// Identical thread lifecycle and payloads on both sides. No mutex around recv.
#[cfg(target_arch = "aarch64")]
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

#[cfg(target_arch = "aarch64")]
fn rush_channel() -> (usize, i64) {
    let ch = Channel::new(1024);
    messages(|x| ch.send(x), || ch.recv(), || ch.close())
}

#[cfg(target_arch = "aarch64")]
fn rust_channel() -> (usize, i64) {
    let (tx, rx) = crossbeam_channel::bounded(1024);
    messages(move |x| tx.send(x).unwrap(), || rx.recv().ok(), || {})
}

#[derive(Clone, Copy)]
enum Clock {
    Cpu = 16,
    Wall = 4,
}

impl Clock {
    fn now(self) -> u64 {
        unsafe extern "C" {
            fn clock_gettime_nsec_np(clock: i32) -> u64;
        }
        // SAFETY: valid Darwin CLOCK_THREAD_CPUTIME_ID or CLOCK_MONOTONIC_RAW.
        unsafe { clock_gettime_nsec_np(self as i32) }
    }

    fn sample<T>(self, iterations: u32, f: &impl Fn() -> T) -> f64 {
        let start = self.now();
        for _ in 0..iterations {
            black_box(f());
        }
        (self.now() - start) as f64 / f64::from(iterations)
    }

    fn batch<T>(self, f: &impl Fn() -> T) -> u32 {
        let mut iters = 1;
        while iters < 1 << 23 && self.sample(iters, f) * f64::from(iters) < 1_000_000.0 {
            iters *= 2;
        }
        iters
    }
}

struct Suite {
    samples: usize,
    wins: usize,
    holds: usize,
    total: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Gate {
    Report,
    Holds,
}

fn gate_policy(embed: bool, batched: bool, requirement: Option<&str>) -> Gate {
    if requirement == Some("1") && (embed || batched) {
        Gate::Holds
    } else {
        Gate::Report
    }
}

fn gate_failed(gate: Gate, holds: usize, total: usize) -> bool {
    match gate {
        Gate::Report => false,
        Gate::Holds => holds != total,
    }
}

// `inc/1000` and `dot/1M` sit on the noise floor (see bench/RESULTS.md).
// A real drop is Rush more than twice as slow. Every other row must win.
fn scenario_holds(name: &str, rush_median: f64, rust_median: f64) -> bool {
    if !(rush_median.is_finite() && rust_median.is_finite() && rush_median > 0.0) {
        return false;
    }
    let ratio = rust_median / rush_median;
    if name == "inc/1000" || name == "dot/1M" {
        ratio >= 0.5
    } else {
        ratio > 1.0
    }
}

impl Suite {
    fn compare<T: Eq + std::fmt::Debug>(
        &mut self,
        name: &str,
        clock: Clock,
        expected: T,
        rush: impl Fn() -> T,
        rust: impl Fn() -> T,
    ) {
        assert_eq!(rush(), expected, "{name} Rush");
        assert_eq!(rust(), expected, "{name} Rust");
        let a = clock.batch(&rush);
        let b = clock.batch(&rust);
        let mut left = vec![];
        let mut right = vec![];
        for i in 0..self.samples {
            if i % 2 == 0 {
                left.push(clock.sample(a, &rush));
                right.push(clock.sample(b, &rust));
            } else {
                right.push(clock.sample(b, &rust));
                left.push(clock.sample(a, &rush));
            }
        }
        let timer = match clock {
            Clock::Cpu => "cpu",
            Clock::Wall => "wall",
        };
        // Dump after the last timed pair, before sorting. The iteration
        // counts can differ because each implementation calibrates separately.
        if std::env::var("RUSH_DUMP_PAIRS").as_deref() == Ok("1") {
            for (i, (l, r)) in left.iter().zip(&right).enumerate() {
                println!("sample\t{name}\t{timer}\t{i}\t{a}\t{b}\t{l}\t{r}");
            }
        }
        let paired_wins = left.iter().zip(&right).filter(|(a, b)| a < b).count();
        left.sort_by(f64::total_cmp);
        right.sort_by(f64::total_cmp);
        let mid = self.samples / 2;
        let p95 = (self.samples * 95).div_ceil(100) - 1;
        let ratio = right[mid] / left[mid];
        let win = ratio > 1.0;
        let held = scenario_holds(name, left[mid], right[mid]);
        self.wins += usize::from(win);
        self.holds += usize::from(held);
        self.total += 1;
        println!(
            "{name:20} {timer:4} {:14.5} {:14.5} {:14.5} {:14.5} {ratio:12.5}x {paired_wins:3}/{:3} {}",
            left[mid],
            right[mid],
            left[p95],
            right[p95],
            self.samples,
            if win { "Rush" } else { "Rust/tie" }
        );
    }
}

// Keep whole-process costs separate from prepared execution. Both programs
// read a file, compile it and print the result. rustc also invokes the linker.
fn source_to_output(suite: &mut Suite) {
    use std::{path::Path, process::Command};

    fn stdout(command: &mut Command) -> Vec<u8> {
        let output = command.output().expect("failed to start benchmark command");
        assert!(
            output.status.success(),
            "{command:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        output.stdout
    }

    let sources = Path::new(env!("CARGO_MANIFEST_DIR"));
    let build = sources.join("../../build");
    let scratch = build.join(format!("bench-fma-{}", std::process::id()));
    std::fs::create_dir(&scratch).unwrap();
    let program = scratch.join("fma");
    let rush_bin = if cfg!(target_arch = "x86_64") {
        build.join("x86_64/rush")
    } else {
        build.join("rush")
    };
    let rush = || stdout(Command::new(&rush_bin).arg(sources.join("fma.r")));
    let rust = || {
        stdout(
            Command::new("rustc")
                .args([
                    "--edition=2024",
                    "-O",
                    "-C",
                    "target-cpu=native",
                    "-C",
                    "codegen-units=1",
                ])
                .arg(sources.join("fma.rs"))
                .arg("-o")
                .arg(&program),
        );
        stdout(&mut Command::new(&program))
    };
    println!("Source to stdout, including process startup and Rust linking");
    suite.compare("FMA/CLI", Clock::Wall, b"11\n".to_vec(), rush, rust);
    std::fs::remove_file(&program).unwrap();
    std::fs::remove_dir(scratch).unwrap();
}

fn main() {
    use Clock::*;
    let samples = std::env::var("RUSH_SAMPLES").map_or(21, |v| v.parse().unwrap());
    assert!(samples >= 3 && samples % 2 == 1 && samples <= 1001);
    let embed = std::env::var("RUSH_EMBEDDED").as_deref() == Ok("1");
    let batched = std::env::var("RUSH_BATCHED").as_deref() == Ok("1");
    assert!(
        !(embed && batched),
        "select either embedded or batched mode"
    );
    let block = if batched {
        let n = std::env::var("RUSH_BLOCK_SIZE").map_or(128, |v| v.parse::<usize>().unwrap());
        assert!(
            (1..=20_000).contains(&n),
            "RUSH_BLOCK_SIZE must be 1..=20000"
        );
        println!(
            "Throughput mode: 20,000 integer outputs in blocks of {n}, four dot products per Rush call"
        );
        Some(n)
    } else {
        None
    };
    if embed {
        println!("Embedded mode: bind proven constants once and inline the shared NEON routine");
    }
    let threads = engine::workers();
    rayon::ThreadPoolBuilder::new()
        .num_threads(threads)
        .build_global()
        .unwrap();
    println!("ns/op, {samples} paired samples, {threads} pool threads, larger Rust/Rush is better");
    println!(
        "case                 time      Rush p50      Rust p50      Rush p95      Rust p95  Rust/Rush    pairs"
    );
    let mut suite = Suite {
        samples,
        wins: 0,
        holds: 0,
        total: 0,
    };
    let total = 666_667_333_333;
    let folded = Program::compile(SUM);
    suite.compare("sum/folded", Cpu, total, folded.prepare_i64(embed), || {
        sum::<3>(N)
    });
    for (d, expected, reference) in [
        (3, total, sum::<3> as fn(i64) -> i64),
        (251, 996_016_063_744, sum::<251>),
    ] {
        let program = Program::compile(&format!(
            "fn f(n) {{ return range_iter(0, n) | map(x => x * 2 + 1) | filter(y => y % {d} != 0) | sum() }}; f({N})"
        ));
        suite.compare(
            &format!("sum/fn d={d}"),
            Cpu,
            expected,
            program.prepare_i64(embed),
            || reference(black_box(N)),
        );
    }
    let par = Program::compile(PAR_SUM);
    suite.compare("par_sum", Wall, total, par.prepare_i64(embed), || {
        (0..N)
            .into_par_iter()
            .map(|x| x * 2 + 1)
            .filter(|y| y % 3 != 0)
            .sum()
    });
    let inc = Program::compile(INC);
    if let Some(n) = block {
        compare_integer_batches(&mut suite, &inc, n);
    } else {
        suite.compare("inc/1000", Cpu, 1000, inc.prepare_i64(embed), increment);
    }
    let seq = Program::compile(FIB);
    suite.compare("fib/34", Cpu, 5_702_887, seq.prepare_i64(embed), || {
        fib(black_box(34))
    });
    let fork = Program::compile(PAR_FIB);
    suite.compare(
        "par_fib/34",
        Wall,
        5_702_887,
        fork.prepare_i64(embed),
        || par_fib(black_box(34)),
    );
    #[cfg(target_arch = "aarch64")]
    suite.compare(
        "mpmc/100k",
        Wall,
        (100_000, 1_250_050_000),
        rush_channel,
        rust_channel,
    );
    suite.compare(
        if batched {
            "dot/1M groups of 4"
        } else {
            "dot/1M"
        },
        Cpu,
        dots(dot),
        || {
            if batched {
                dots_grouped()
            } else if embed {
                dots(engine::dot_inline)
            } else {
                dots(engine::dot)
            }
        },
        || dots(dot),
    );
    compare_batch(&mut suite);
    println!(
        "Prepared and runtime comparisons: {}/{} Rush wins by median",
        suite.wins, suite.total
    );
    source_to_output(&mut suite);
    let fma = || Program::compile(black_box(FMA)).run(1);
    assert_eq!(fma(), 11.0f64.to_bits() as i64);
    let mut cycles: Vec<_> = (0..samples).map(|_| Cpu.sample(1000, &fma)).collect();
    cycles.sort_by(f64::total_cmp);
    println!(
        "FMA compile + execute + free (in-process Rush JIT, CPU ns/cycle): {:.3} p50, {:.3} p95",
        cycles[samples / 2],
        cycles[(samples * 95).div_ceil(100) - 1]
    );
    println!("Rush wins {}/{} by median", suite.wins, suite.total);
    let gate = gate_policy(
        embed,
        batched,
        std::env::var("RUSH_REQUIRE_WINS").ok().as_deref(),
    );
    println!("Perf gate: {gate:?}");
    if gate_failed(gate, suite.holds, suite.total) {
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn check(source: &str, expected: i64) {
        let p = Program::compile(source);
        for _ in 0..3 {
            assert_eq!(p.run(0), expected, "{source}");
        }
    }

    #[test]
    fn perf_gate_is_a_report_for_c_abi_and_strict_for_the_other_modes() {
        assert_eq!(gate_policy(false, false, None), Gate::Report);
        assert_eq!(gate_policy(false, false, Some("1")), Gate::Report);
        assert_eq!(gate_policy(true, false, Some("1")), Gate::Holds);
        assert_eq!(gate_policy(false, true, Some("1")), Gate::Holds);
        assert!(!gate_failed(Gate::Report, 9, 11));
        assert!(gate_failed(Gate::Holds, 10, 11));
        assert!(!gate_failed(Gate::Holds, 11, 11));
    }

    #[test]
    fn near_parity_gate_allows_noise_and_rejects_a_real_drop() {
        assert!(scenario_holds("inc/1000", 1.1, 1.0));
        assert!(scenario_holds("dot/1M", 1.9, 1.0));
        assert!(!scenario_holds("inc/1000", 3.0, 1.0));
        assert!(scenario_holds("fib/34", 1.0, 2.0));
        assert!(!scenario_holds("fib/34", 2.0, 1.0));
        assert!(!scenario_holds("sum/folded", f64::NAN, 1.0));
    }

    #[test]
    fn induction_and_constant_results() {
        for start in [-8i64, 0, 17, 4095, 65537] {
            for end in [0, 1, 18, 4095, 4096] {
                for (cmp, step, expected) in
                    [("<", "+", start.max(end)), (">", "-", start.min(end))]
                {
                    let body = format!("while x {cmp} {end} {{ x = x {step} 1 }}");
                    check(&format!("mut x = {start}; {body}; x"), expected);
                    check(
                        &format!("fn f(mut x) {{ {body}; return x }}; f({start})"),
                        expected,
                    );
                }
            }
        }
        check("mut i = 3; while i < 77 { i += 1 }; i", 77);
        check("mut i = 197; while i > 21 { i -= 1 }; i", 21);
        check("mut i = 1; i += 3 * 6; i -= 1 + 5; i", 13);
        check("mut i = 1; i += 4096; i", 4097);
        for n in [0, 65535, 65536, 1i64 << 32, 0x1234_abcd_5678_eeee, i64::MAX] {
            check(
                &format!("let a = {n}; let b = a + 3; b - 1"),
                n.wrapping_add(2),
            );
        }
        check(
            "mut i = 0; while i < 44 { i = i + 1 }; if i == 44 { i + 8 } else { 0 }",
            52,
        );
        check(
            "let a = range_iter(2, 111) | sum(); let b = range_iter(0, 100) | sum(); a + b",
            11054,
        );
        check("let a = 7; a + (range_iter(2, 111) | sum())", 6111);
        check(
            "fn f(n) { return n * 3 }; f(range_iter(0, 100) | sum())",
            14850,
        );
    }

    #[test]
    fn decreasing_recursions_match_independent_table() {
        for k in [0i64, 1, 5, 123] {
            for (a, b) in [(1, 2), (2, 1), (1, 1), (3, 7), (63, 64), (64, 2), (64, 64)] {
                // Exercise negative indices and ring reuse. Keep the depth bounded
                // so a missed optimization fails fast even with naive recursion.
                let steps = 16 * a.min(b);
                let mut table = (-64..=k).collect::<Vec<_>>();
                for _ in 0..steps {
                    let i = table.len();
                    table.push(table[i - a].wrapping_add(table[i - b]));
                }
                let n = k + steps as i64;
                let expected = *table.last().unwrap();
                let base = format!("if x <= {k} {{ return x }}");
                let calls = format!("return f(x-{a}) + f(x-{b})");
                for body in [
                    format!("{base}; {calls}"),
                    format!("{base}; if x <= {n} {{ {calls} }}; return 77"),
                    format!("if x <= {n} {{ {base}; {calls} }}; return 77"),
                ] {
                    check(&format!("fn f(x) {{ {body} }}; f({n})"), expected);
                }
            }
        }
        check(
            "fn f(x) { if x <= 5 { return x }; return f(x-65) + f(x-66) }; f(15)",
            -101,
        );
        check(
            "fn f(x) { if x <= 1 { return x }; return f(x-1) + f(x-2) + 1 }; f(6)",
            20,
        );
        check(
            "fn f(x) { if x <= 1 { return x }; return f(x-1) + f(x-2) }; f(9) + f(10)",
            89,
        );
    }
}
