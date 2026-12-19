# rand

Zero-dependency pure-Rush random number generation library (deterministic PRNGs, RFC 8439 ChaCha20 CSPRNG, OS entropy, probability distributions, unbiased shuffling, sampling, Vose Alias Table, and random strings/tokens).

## Modules

- [bits.r](src/bits.r) — `rand_u64`, `rand_lshr64`, `rand_rotl64`, `rand_rotr32`, `rand_u64_to_f64_unit`, `rand_u64_to_f64_open`, `rand_le_u32`/`rand_st_le_u32`, `rand_le_u64`/`rand_st_le_u64`, `rand_unbiased_limit63`.
- [prng.r](src/prng.r) — `SplitMix64`, `Xoshiro256pp` (`xoshiro_jump`, `xoshiro_long_jump`, `xoshiro_fork`), `Pcg32` (`pcg32_new`, `pcg32_next_u32`, `pcg32_next_u64`), and unified `rng_*` API (`rng_new`, `rng_next_u64`, `rng_next_u32`, `rng_bool`, `rng_bernoulli`, `rng_below`, `rng_range`, `rng_range_inclusive`, `rng_f64`, `rng_f64_open`, `rng_f64_range`, `rng_fill_bytes`, `rng_jump`, `rng_fork`).
- [csprng.r](src/csprng.r) — standalone RFC 8439 `ChaCha20Rng` (`csprng_from_key_nonce`, `csprng_from_seed`, `csprng_from_u64`, `csprng_reseed`, `csprng_fill_bytes`, `csprng_next_u32`, `csprng_next_u64`, `csprng_below`, `csprng_range`, `csprng_f64`, `csprng_zeroize`).
- [dist.r](src/dist.r) — `rand_normal_std`, `rand_normal`, `rand_log_normal`, `rand_exponential`, `rand_gamma`, `rand_beta`, `rand_cauchy`, `rand_poisson`, `rand_binomial`, `rand_geometric`, `rand_pareto`, `rand_triangular`.
- [sample.r](src/sample.r) — Fisher-Yates (`rand_shuffle_i64`, `rand_shuffle_f64`, `rand_shuffle_u8`), Algorithm R reservoir sampling (`rand_sample_indices`, `rand_reservoir_i64`), weighted sampling (`rand_weighted_index`), Vose Alias Table (`AliasTable`, `rand_alias_new`, `rand_alias_sample`), strings (`rand_hex`, `rand_from_alphabet`, `rand_alnum`).
- [os.r](src/os.r) — OS entropy backed by `io_random` (`rand_os_bytes`, `rand_os_u64`, `rand_os_u32`, `rand_os_below`, `rand_os_range`, `rand_os_f64`, `rand_os_hex`, `rand_os_token_urlsafe`, `rand_os_alnum`, `rng_from_os`, `csprng_from_os`).

## Capabilities

- `host:io` (for `io_random` in `os.r`).

## Verification

Tested in both JIT and AOT via `packages/rand/tests/test.r`, covering official SplitMix64, Xoshiro256++ (including `jump` and `long_jump`), PCG32, and RFC 8439 ChaCha20 vectors, unbiased range/shuffle uniformity, all 12 distributions, Vose Alias Table, string/token generators, and OS entropy.
