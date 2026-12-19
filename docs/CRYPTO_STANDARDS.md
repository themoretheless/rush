# Криптографические стандарты и RFC в `packages/crypto`

Пакет `packages/crypto` реализован на **чистом Rush** без внешних зависимостей и без вызовов `io_*`.

## 1. Хеш-функции, MAC и KDF

| Стандарт | Модуль | Основные функции |
| --- | --- | --- |
| RFC 6234 (SHA-256) | `sha256.r` | `sha256_bytes`, `sha256_hex`, `sha256_str` |
| FIPS 180-4 (SHA-384 / SHA-512) | `sha512.r` | `sha384_bytes/hex/str`, `sha512_bytes/hex/str`, `hmac_sha384_bytes/hex`, `hmac_sha512_bytes/hex` |
| RFC 2104 / RFC 4231 (HMAC-SHA256) | `hmac.r` | `ct_eq_buf`, `ct_eq_str`, `hmac_sha256_bytes/hex/str` |
| RFC 5869 (HKDF) / RFC 2898 (PBKDF2) | `hkdf.r` | `hkdf_sha256_*`, `pbkdf2_hmac_sha256_*` |
| **ГОСТ Р 34.11-2012 «Стрибог» (RFC 6986)** | `gost_streebog.r` | `streebog256_bytes/hex/str`, `streebog512_bytes/hex/str` |
| **HMAC-Streebog & KDF (RFC 7836)** | `gost_streebog.r` | `hmac_streebog256_bytes`, `hmac_streebog512_bytes`, `kdf_gostr3411_2012_256` |

## 2. Симметричное шифрование, режимы и AEAD

| Стандарт | Модуль | Основные функции |
| --- | --- | --- |
| RFC 8439 (ChaCha20 / XChaCha20-Poly1305) | `chacha20.r` | `chacha20_poly1305_seal/open`, `xchacha20_poly1305_seal/open`, `poly1305_mac` |
| FIPS 197 / NIST SP 800-38D (AES-GCM) | `aes_gcm.r` | `aes_encrypt_block`, `aes128_gcm_seal/open`, `aes256_gcm_seal/open` |
| RFC 3602 (CBC), RFC 3686 (CTR), RFC 3394 (KW) | `aes_modes.r` | `aes_decrypt_block`, `aes_cbc_encrypt/decrypt`, `aes_ctr_xor`, `aes_kw_wrap/unwrap` |
| **ГОСТ Р 34.12-2015 «Кузнечик» (RFC 7801)** | `gost_cipher.r` | `kuznyechik_encrypt_block`, `kuznyechik_decrypt_block` |
| **ГОСТ Р 34.12-2015 «Магма» (RFC 8891, param-Z)** | `gost_cipher.r` | `magma_encrypt_block`, `magma_decrypt_block` |
| **ГОСТ Р 34.13-2015 (CTR, CBC/PKCS#7, OMAC)** | `gost_cipher.r` | `kuznyechik_ctr`, `kuznyechik_cbc_encrypt/decrypt`, `kuznyechik_omac`, `magma_ctr`, `magma_omac` |
| **MGM AEAD (RFC 9058, Kuznyechik)** | `gost_cipher.r` | `kuznyechik_mgm_seal`, `kuznyechik_mgm_open` |

> Все расшифровывающие функции (AEAD, CBC, AES-KW) выполняют проверку тега/padding за постоянное время и зануляют выходной буфер с возвратом `-5` при ошибке.

## 3. Асимметричная криптография

| Стандарт | Модуль | Основные функции |
| --- | --- | --- |
| RFC 7748 (X25519) / RFC 8032 (Ed25519) | `curve25519.r` | `x25519_public_key`, `x25519_shared_secret`, `ed25519_public_key`, `ed25519_sign`, `ed25519_verify` |
| Generic Prime-Field ECC (CIOS Montgomery, 16-bit limbs) | `ecc_prime.r` | `EccCurve`, `bn_*`, `ecc_scalarmult_mont`, `ecc_point_on_curve`, `ecc_shamir_mul` |
| FIPS 186-4 / SEC 1 / RFC 6979 (NIST P-256) | `p256.r` | `p256_public_key`, `p256_ecdh`, `p256_ecdsa_sign/verify`, `p256_sig_to_der/from_der`, `spki_encode_p256_*`, `pkcs8_encode_p256_pem` |
| **ГОСТ Р 34.10-2012 256/512 (RFC 7091) & VKO (RFC 7836)** | `gost_sign.r` | `gost3410_256_*`, `gost3410_512_*`, `gost_vko_256`, `spki_encode_gost256_*`, `pkcs8_encode_gost256_pem` |

### Порядок байтов для ГОСТ

- **Стрибог (RFC 6986 / RFC 7836):** выходные функции `streebog256_*` и `streebog512_*` возвращают стандартный потоковый порядок байтов RFC 7836 / OpenSSL (`streebog256("") = 3f539a21...`, `streebog512("") = 8e945da2...`). В числовой нотации RFC 6986 (§10.1 M1) это эквивалентно развороту байтов дайджеста.
- **ГОСТ Р 34.10-2012 (RFC 9215):** публичный ключ — `X_le || Y_le` (64 / 128 байт, внутри `OCTET STRING` в SPKI `BIT STRING`). Подпись — `s_be || r_be` (64 / 128 байт). Дайджест интерпретируется как little-endian целое `e = alpha mod q` (при `e == 0` берётся `e = 1`).
- **Кривые:** 256-bit — `CryptoPro-A` / `id-tc26-gost-3410-12-256-paramSetB` (`1.2.643.7.1.2.1.1.2`, RFC 7091 §7.1); 512-bit — `id-tc26-gost-3410-12-512-paramSetA` (`1.2.643.7.1.2.1.2.1`, RFC 7836 App A.1).

## 4. PKI, сертификаты, CSR, CRL и CMS

| Стандарт | Модуль | Возможности |
| --- | --- | --- |
| RFC 7468 (PEM) | `pem.r` | Кодирование/декодирование PEM-блоков |
| ASN.1 DER | `asn1.r` | Строгий парсер и кодер TLV, OID, времени |
| **RFC 5280 (X.509 v3) & RFC 9215 (GOST X.509)** | `x509.r` | EKU (`2.5.29.37`), SKI (`2.5.29.14`), AKI (`2.5.29.35`), 3-уровневые цепочки `x509_verify_chain_3`, проверка подписей Ed25519 / ECDSA-P256-SHA256 / ECDSA-P256-SHA384 / GOST3410-2012-256 / GOST3410-2012-512, генерация P-256 и GOST-256 сертификатов с ИНН (`1.2.643.3.131.1.1`), ОГРН (`1.2.643.100.1`), СНИЛС (`1.2.643.100.3`), ИНН ЮЛ (`1.2.643.100.4`), ОГРНИП (`1.2.643.100.5`) |
| **RFC 2986 (PKCS#10 CSR)** | `pki.r` | Генерация (`csr_generate_ed25519/p256/gost256`), парсинг (`csr_parse_pem`), проверка (`csr_verify`), выпуск сертификата (`csr_sign_ed25519`) |
| **RFC 5280 (CRL v2)** | `pki.r` | `crl_generate_ed25519`, `crl_parse_pem`, `crl_verify`, `crl_is_revoked` |
| **RFC 5652 (CMS / PKCS#7 SignedData detached)** | `pki.r` | `cms_sign_detached_ed25519`, `cms_sign_detached_gost256`, `cms_sign_detached_attrs_gost256` (`signedAttrs`), `cms_parse_pem`, `cms_verify_detached`, `cms_verify_detached_trusted` |
| **RFC 5958 Encrypted PKCS#8 (PBES2)** | `pki.r` | `pkcs8_encrypt_pem`, `pkcs8_decrypt_pem` (`PBKDF2-HMAC-SHA256` + `AES-256-CBC`) |

## 5. Гарантии безопасности (Hardening)

1. **X.509 v3 / CRL (RFC 5280):**
   - Сверка `tbs.signature == outer.signatureAlgorithm` по сырым байтам DER (отклонение подмены алгоритма/параметров).
   - Отклонение любых неизвестных расширений с флагом `critical = TRUE` (например, `NameConstraints` без обработчика).
   - Сравнение DN издателя и субъекта по сырым DER-байтам (`x509_der_dn_eq`, защита от comma-injection в строковом представлении).
   - Проверка параметров кривой в SPKI (`prime256v1` для P-256, `paramSetB`/`CryptoPro-A` для GOST-256, `paramSetA` для GOST-512) в сертификатах, CSR и CMS.
   - В цепочках (`x509_verify_chain`, `x509_verify_chain_3`, `x509_verify_chain_strict`) проверяются `is_ca`, `keyCertSign`, `pathLen`, `AKI == issuer.SKI`, подпись root CA, а также `cRLSign`, свежесть CRL (`crl_verify_at`) и обязательный timestamp (`now_unix_secs > 0` в строгом режиме).
   - Генераторы сертификатов формируют уникальные положительные 63-битные серийные номера на основе SHA-256 от ключа и DN (вместо константы `1`).
2. **Подписи, DER и CMS:**
   - `p256_sig_from_der` требует строгого канонического DER (запрет отрицательных `INTEGER`, лишних ведущих `0x00`, long-form длин и хвостовых байт).
   - `p256_ecdsa_verify_digest_strict` дополнительно отклоняет маллеабельные high-S подписи (`s > floor(n/2)`).
   - `cms_verify_detached` поддерживает `signedAttrs` (`contentType` + `messageDigest` по RFC 5652 §5.4); `cms_verify_detached_trusted` проверяет доверие к сертификату подписанта по доверенному CA, срок действия и бит `digitalSignature`.
3. **Side-channels и зануление секретов:**
   - **Zero-branch** арифметика поля (`bn_ct_select`, branchless `bn_sub_raw`, `bn_mod_add`, `bn_mod_sub`, финальная редукция `bn_mont_mul_raw`) + **complete projective formulas** (Renes-Costello-Batina 2015, Algorithms 1 & 3) и фиксированный Montgomery ladder в `ecc_scalarmult_mont` (единый путь выполнения для всех точек `O+O`, `O+P`, `P+P`, `P+(-P)` и всех `n * 16` бит скаляра).
   - Branchless проверка PKCS#7 padding (`pkcs7_unpad_ct`) в `aes_cbc_decrypt` и `kuznyechik_cbc_decrypt` с полным занулением буфера при ошибке (`-5`).
   - Строгие парсеры: отклонение перевёрнутых интервалов `not_before > not_after` (X.509) и `next_update < this_update` (CRL), обязательная проверка PRF OID `hmacWithSHA256` и отсутствие хвостовых байт в `pkcs8_decrypt_pem`.
   - Полное зануление временных секретов (`d`, `k`, `k_inv`, промежуточных Монтгомери-значений, раундовых ключей AES/Kuznyechik/Magma, ключей PBKDF2 и буферов расшифрованного PKCS#8).
   - Примечание: табличные S-box AES/Кузнечика/Стрибога остаются программной реализацией без аппаратных инструкций (AES-NI / ARMv8 Crypto) — для сред с недоверенным общим L1-кешем рекомендуется ChaCha20-Poly1305 или OpenSSL TLS runtime.
