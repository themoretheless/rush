# `compress` — RFC 1951/1952/1950 Deflate, Gzip и Inflate на чистом Rush

Выделенный пакет сжатия и распаковки (`inflate`, `deflate`, `gzip`) поверх [`crypto`](file:///Users/themoretheless/Documents/Sources/rush/packages/crypto/README.md).

- [inflate.r](file:///Users/themoretheless/Documents/Sources/rush/packages/compress/src/inflate.r) — `inflate_raw`, `inflate_raw_into`, `compress_err` (Stored, Fixed & Dynamic Huffman)
- [deflate.r](file:///Users/themoretheless/Documents/Sources/rush/packages/compress/src/deflate.r) — `deflate_decode`, `deflate_raw_encode`, `deflate_encode` (LZ77 + Adler-32)
- [gzip.r](file:///Users/themoretheless/Documents/Sources/rush/packages/compress/src/gzip.r) — `gzip_encode`, `gzip_encode_stored`, multi-member `gzip_decode` (+ CRC-32)
- [tests/test.r](file:///Users/themoretheless/Documents/Sources/rush/packages/compress/tests/test.r) — юнит-тесты
