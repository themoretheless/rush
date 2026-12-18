// http — Ultra-Fast, Zero-Allocation Pooled HTTP/1.1 + HTTP/2 + HTTP/3 (QUIC) Client in Pure Rush 0.1.0
//
// Modular architecture decomposed into single-responsibility submodules on top of
// `crypto`, `encoding`, and `compress`:

use math
use crypto
use encoding
use compress

pub mod core
pub mod cts
pub mod exchange
pub mod pool
pub mod h1
pub mod stream
pub mod async_pool
pub mod h2
pub mod h3
pub mod context
pub mod handlers
pub mod cookies
pub mod decompress
pub mod auth
pub mod content
pub mod client
