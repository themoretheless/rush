# `crypto` — криптографические хеши и контрольные суммы на чистом Rush

Выделенный пакет без зависимостей (`sha256`, `md5`, `checksum`), используется в [`compress`](file:///Users/themoretheless/Documents/Sources/rush/packages/compress/README.md) и [`http`](file:///Users/themoretheless/Documents/Sources/rush/packages/http/README.md).

- [sha256.r](file:///Users/themoretheless/Documents/Sources/rush/packages/crypto/src/sha256.r) — `sha256_hex`, `sha256_str` (RFC 6234)
- [md5.r](file:///Users/themoretheless/Documents/Sources/rush/packages/crypto/src/md5.r) — `md5_hex`, `md5_str` (RFC 1321)
- [checksum.r](file:///Users/themoretheless/Documents/Sources/rush/packages/crypto/src/checksum.r) — `crc32`, `adler32`
- [tests/test.r](file:///Users/themoretheless/Documents/Sources/rush/packages/crypto/tests/test.r) — юнит-тесты
