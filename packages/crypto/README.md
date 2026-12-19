# `crypto` — криптография, AEAD, Curve25519 и X.509/PEM на чистом Rush

Выделенный пакет без зависимостей, используется в [`compress`](../compress/README.md), [`http`](../http/README.md) и [`hub`](../hub/README.md).

- [sha256.r](src/sha256.r) — `sha256_bytes`, `sha256_hex`, `sha256_str` (RFC 6234)
- [sha512.r](src/sha512.r) — `sha384_*`, `sha512_*`, `hmac_sha384_*`, `hmac_sha512_*` (FIPS 180-4 / RFC 2104 / RFC 4231)
- [hmac.r](src/hmac.r) — `ct_eq_buf`, `ct_eq_str`, `hmac_sha256_bytes`, `hmac_sha256_hex`, `hmac_sha256_str` (RFC 2104 / RFC 4231)
- [hkdf.r](src/hkdf.r) — `hkdf_sha256_*` (RFC 5869), `pbkdf2_hmac_sha256_*` (RFC 2898)
- [gost_streebog.r](src/gost_streebog.r) — ГОСТ Р 34.11-2012 «Стрибог» 256/512 (RFC 6986), HMAC-Streebog и `kdf_gostr3411_2012_256` (RFC 7836)
- [chacha20.r](src/chacha20.r) — `hchacha20`, `chacha20_xor`, `poly1305_mac`, `chacha20_poly1305_seal/open`, `xchacha20_poly1305_seal/open` (RFC 8439)
- [aes_gcm.r](src/aes_gcm.r) — `aes_encrypt_block`, `aes_gcm_seal/open`, `aes128_gcm_seal/open`, `aes256_gcm_seal/open` (FIPS 197 / NIST SP 800-38D)
- [aes_modes.r](src/aes_modes.r) — `aes_decrypt_block`, `aes_cbc_encrypt/decrypt` (RFC 3602), `aes_ctr_xor` (RFC 3686), `aes_kw_wrap/unwrap` (RFC 3394)
- [gost_cipher.r](src/gost_cipher.r) — ГОСТ Р 34.12-2015 «Кузнечик» (RFC 7801) и «Магма» (RFC 8891), режимы ГОСТ Р 34.13-2015 (CTR, CBC/PKCS#7, OMAC), MGM AEAD (RFC 9058)
- [ecc_prime.r](src/ecc_prime.r) — обобщённая арифметика больших чисел (16-bit limbs, CIOS Montgomery) и точек эллиптических кривых
- [p256.r](src/p256.r) — NIST P-256 ECDH, ECDSA (RFC 6979 low-S), DER/SPKI/PKCS#8 (FIPS 186-4 / SEC 1)
- [gost_sign.r](src/gost_sign.r) — ГОСТ Р 34.10-2012 256/512 (RFC 7091), VKO-256 (RFC 7836), SPKI/PKCS#8 (RFC 9215)
- [curve25519.r](src/curve25519.r) — `x25519_public_key`, `x25519_shared_secret` (RFC 7748), `ed25519_public_key`, `ed25519_sign`, `ed25519_verify` (RFC 8032)
- [pem.r](src/pem.r) — `pem_b64_encode_into`, `pem_b64_decode_into`, `pem_encode`, `pem_encode_str`, `pem_count_blocks`, `pem_block_label`, `pem_decode_block`, `pem_decode_first` (RFC 7468)
- [asn1.r](src/asn1.r) — строгий DER-парсер и кодер (`asn1_read_tlv`, `asn1_oid_to_str`, `asn1_parse_time`, `asn1_write_*`)
- [x509.r](src/x509.r) — X.509 v3 (RFC 5280 / RFC 9215): EKU, SKI, AKI, 3-уровневые цепочки (`x509_verify_chain_3`), Ed25519 / P-256 / GOST-256/512, ИНН/ОГРН/СНИЛС
- [pki.r](src/pki.r) — PKCS#10 CSR (RFC 2986), CRL v2 (RFC 5280), CMS/PKCS#7 SignedData detached (RFC 5652)
- [md5.r](src/md5.r) — `md5_hex`, `md5_str` (RFC 1321)
- [checksum.r](src/checksum.r) — `crc32`, `adler32`
- [tests/test.r](tests/test.r) — юнит-тесты (RFC/NIST/GOST векторы)

Полная сводка поддерживаемых стандартов: [docs/CRYPTO_STANDARDS.md](../../docs/CRYPTO_STANDARDS.md).
