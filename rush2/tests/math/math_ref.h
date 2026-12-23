// The functions of the system in f64, and those it does not have, as references for f32
static double r_sigmoid(double x) { return x >= 0 ? 1 / (1 + exp(-x)) : exp(x) / (1 + exp(x)); }
static double r_silu(double x) { return x < -800 ? -0.0 : x * r_sigmoid(x); }
static double r_gelu(double x) { return x < -40 ? -0.0 : x * 0.5 * erfc(-x * 0.70710678118654752440); }
static double r_softplus(double x) { return x > 40 ? x : log1p(exp(x)); }
static double r_rsqrt(double x) { return 1 / sqrt(x); }
static double r_fract(double x) { return x - floor(x); }
static double r_gamma(double x) { return x <= 0 && x == floor(x) && x != 0 ? NAN : tgamma(x); }
