# `crypto` — криптографические хеши и контрольные суммы на чистом Rush

Выделенный пакет без зависимостей (`sha256`, `md5`, `checksum`), используется в [`compress`](../compress/README.md) и [`http`](../http/README.md).

- [sha256.r](src/sha256.r) — `sha256_hex`, `sha256_str` (RFC 6234)
- [md5.r](src/md5.r) — `md5_hex`, `md5_str` (RFC 1321)
- [checksum.r](src/checksum.r) — `crc32`, `adler32`
- [tests/test.r](tests/test.r) — юнит-тесты
