# `encoding` — Base64 и URL-кодирование на чистом Rush

Выделенный пакет без зависимостей (`base64`, `url`), используется в [`http`](../http/README.md).

- [base64.r](src/base64.r) — `base64_encode_into`, `base64_encode` (RFC 4648)
- [url.r](src/url.r) — `url_encode`, `url_encode_into`, `url_decode`, `url_decode_into` (RFC 3986)
- [tests/test.r](tests/test.r) — юнит-тесты
