// Probability distributions over Xoshiro256++ (Pure Rush, uses `math`)

// Standard normal N(0, 1) via Marsaglia polar method.
pub fn rand_normal_std(mut rng: Xoshiro256pp) -> float {
    while 1 == 1 {
        let u = 2.0 * rng_f64(rng) - 1.0
        let v = 2.0 * rng_f64(rng) - 1.0
        let s = u * u + v * v
        if s > 0.0 && s < 1.0 {
            return u * sqrt(-2.0 * log(s) / s)
        }
    }
    return 0.0
}

pub fn rand_normal(mut rng: Xoshiro256pp, mean: float, stddev: float) -> float {
    return mean + stddev * rand_normal_std(rng)
}

pub fn rand_log_normal(mut rng: Xoshiro256pp, mu: float, sigma: float) -> float {
    return exp(mu + sigma * rand_normal_std(rng))
}

pub fn rand_exponential(mut rng: Xoshiro256pp, lambda: float) -> float {
    if lambda <= 0.0 { return 0.0 }
    return -log(rng_f64_open(rng)) / lambda
}

// Gamma(shape, scale) via Marsaglia & Tsang (2000) with Ahrens-Dieter boost for 0 < shape < 1.
pub fn rand_gamma(mut rng: Xoshiro256pp, shape: float, scale: float) -> float {
    if !(shape > 0.0) || !(scale > 0.0) { return 0.0 }
    if shape < 1.0 {
        let u = rng_f64_open(rng)
        return rand_gamma(rng, shape + 1.0, scale) * pow(u, 1.0 / shape)
    }
    let d = shape - (1.0 / 3.0)
    let c = 1.0 / sqrt(9.0 * d)
    while 1 == 1 {
        let x = rand_normal_std(rng)
        let w = 1.0 + c * x
        if w > 0.0 {
            let v = w * w * w
            let u = rng_f64_open(rng)
            let x2 = x * x
            if u < 1.0 - 0.0331 * x2 * x2 {
                return d * v * scale
            }
            if log(u) < 0.5 * x2 + d * (1.0 - v + log(v)) {
                return d * v * scale
            }
        }
    }
    return 0.0
}

pub fn rand_beta(mut rng: Xoshiro256pp, alpha: float, beta: float) -> float {
    if alpha <= 0.0 || beta <= 0.0 { return 0.0 }
    let x = rand_gamma(rng, alpha, 1.0)
    let y = rand_gamma(rng, beta, 1.0)
    let s = x + y
    if s <= 0.0 { return 0.0 }
    return x / s
}

pub fn rand_cauchy(mut rng: Xoshiro256pp, loc: float, scale: float) -> float {
    if scale <= 0.0 { return loc }
    return loc + scale * tan(3.141592653589793 * (rng_f64_open(rng) - 0.5))
}

fn rand_poisson_knuth(mut rng: Xoshiro256pp, lambda: float) -> int {
    let lim = exp(-lambda)
    mut p = 1.0
    mut k = 0
    while 1 == 1 {
        p = p * rng_f64_open(rng)
        if p <= lim { return k }
        k += 1
    }
    return k
}

// Exact Poisson(lambda): Knuth for small lambda, exact chunked Knuth sum up to 10000,
// normal approximation fallback only for extreme lambda > 10000.
pub fn rand_poisson(mut rng: Xoshiro256pp, lambda: float) -> int {
    if !(lambda > 0.0) { return 0 }
    if lambda > 10000.0 {
        let v = int(floor(rand_normal(rng, lambda, sqrt(lambda)) + 0.5))
        if v < 0 { return 0 }
        return v
    }
    mut rem = lambda
    mut total = 0
    while rem > 25.0 {
        total += rand_poisson_knuth(rng, 25.0)
        rem = rem - 25.0
    }
    if rem > 0.0 {
        total += rand_poisson_knuth(rng, rem)
    }
    return total
}

// Geometric distribution: number of failures before the first success (p in (0, 1]).
pub fn rand_geometric(mut rng: Xoshiro256pp, p: float) -> int {
    if p >= 1.0 { return 0 }
    if !(p > 0.0) { return 0 }
    let log_q = log(1.0 - p)
    if !(log_q < 0.0) { return 0 }
    let g = int(floor(log(rng_f64_open(rng)) / log_q))
    if g < 0 { return 0 }
    return g
}

// Exact Binomial(n, p) using Bernoulli trials for small n and geometric waiting times for larger n.
pub fn rand_binomial(mut rng: Xoshiro256pp, n: int, p: float) -> int {
    if n <= 0 || !(p > 0.0) { return 0 }
    if p >= 1.0 { return n }
    if p > 0.5 {
        return n - rand_binomial(rng, n, 1.0 - p)
    }
    if n <= 64 {
        mut ok = 0
        mut i = 0
        while i < n {
            if rng_f64(rng) < p { ok += 1 }
            i += 1
        }
        return ok
    }
    // Geometric waiting-time algorithm (exact, O(n*p))
    let log_q = log(1.0 - p)
    if !(log_q < 0.0) { return 0 }
    mut pos = -1
    mut ok = 0
    while 1 == 1 {
        let skip = int(floor(log(rng_f64_open(rng)) / log_q))
        pos = pos + 1 + skip
        if pos >= n { return ok }
        ok += 1
    }
    return ok
}

pub fn rand_pareto(mut rng: Xoshiro256pp, scale: float, shape: float) -> float {
    if scale <= 0.0 || shape <= 0.0 { return 0.0 }
    return scale / pow(rng_f64_open(rng), 1.0 / shape)
}

pub fn rand_triangular(mut rng: Xoshiro256pp, lo: float, hi: float, mode: float) -> float {
    if hi <= lo { return lo }
    mut m = mode
    if m < lo { m = lo }
    if m > hi { m = hi }
    let u = rng_f64(rng)
    let span = hi - lo
    let fc = (m - lo) / span
    if u < fc {
        return lo + sqrt(u * span * (m - lo))
    }
    return hi - sqrt((1.0 - u) * span * (hi - m))
}
