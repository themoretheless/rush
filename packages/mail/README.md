# `mail` — Продвинутый pure-Rush почтовый пакет с полной поддержкой RFC

`packages/mail` — модульный пакет для Rush 0.1.0, реализующий полный стек стандартов электронной почты поверх существующих пакетов `crypto`, `encoding`, `compress`, `time` и `uuid`:

- **Формат сообщений, заголовки и интернационализация:** RFC 5322, RFC 6530/6532 (UTF-8 email), RFC 2047 (`B`/`Q` encoded-words), RFC 2231 (продолжения и UTF-8 имена файлов), RFC 3492 (Punycode), IDNA2008 (RFC 5890–5895), RFC 3501 §5.1.3 (IMAP Modified UTF-7), RFC 6068 (`mailto:`), RFC 2369 / RFC 8058 (`List-Unsubscribe=One-Click`), RFC 2919 (`List-Id`), RFC 3834 (`Auto-Submitted`).
- **MIME и вложения:** RFC 2045–2049 (`quoted-printable`, `base64`, рекурсивный парсер `MimeTree` с защитой от MIME-бомб), RFC 2183 (`Content-Disposition`), RFC 3676 (`format=flowed; delsp=yes`), RFC 3464 (DSN), RFC 8098 (MDN), `text/calendar` (iCalendar), RFC 4155 (`mbox` с `>From ` экранированием).
- **Аутентификация SASL (RFC 4422):** `PLAIN` (RFC 4616), `LOGIN`, `CRAM-MD5` (RFC 2195), `DIGEST-MD5` (RFC 2831), `SCRAM-SHA-256` и `SCRAM-SHA-256-PLUS` (RFC 5802 / RFC 7677 / RFC 5929 `tls-server-end-point`), `OAUTHBEARER` (RFC 7628), `XOAUTH2`, `EXTERNAL`, `ANONYMOUS` + автоматический выбор лучшего механизма.
- **Криптография и защита почты:** DKIM `ed25519-sha256` (RFC 8463) и `rsa-sha256` (RFC 6376 / RFC 8301 на pure-Rush BigInt), ARC (RFC 8617 цепочка хопов), SPF (RFC 7208 с IPv4/IPv6 CIDR, `include`/`redirect`/`a`/`mx`/`exists`, макросами и строгим лимитом 10 DNS-лукапов), DMARC (RFC 7489), `Authentication-Results` (RFC 8601), MTA-STS (RFC 8461 с wildcard MX), TLS-RPT (RFC 8460), S/MIME `multipart/signed` (RFC 1847 / RFC 8551).
- **Протоколы транспорта и доступа:**
  - **SMTP / ESMTP / Submission / SMTPS / LMTP** (`src/smtp.r`): клиент и переиспользуемый сервер (`SmtpServer`) с `STARTTLS` (RFC 3207), `AUTH` (RFC 4954), `SIZE` (RFC 1870), `8BITMIME` (RFC 6152), `SMTPUTF8` (RFC 6531), `PIPELINING` (RFC 2920), `CHUNKING/BDAT` (RFC 3030), `DSN` (RFC 3461), `ENHANCEDSTATUSCODES` (RFC 3463/2034), `REQUIRETLS` (RFC 8689), `MT-PRIORITY` (RFC 6710), `DELIVERBY` (RFC 2852), `LMTP` (RFC 2033).
  - **IMAP4rev1 / IMAP4rev2** (`src/imap.r`): `STARTTLS` (RFC 2595), `SASL-IR` (RFC 4959), `IDLE` (RFC 2177), `MOVE` (RFC 6851), `UIDPLUS` (RFC 4315), `NAMESPACE` (RFC 2342), `COMPRESS=DEFLATE` (RFC 4978), `CONDSTORE/QRESYNC` (RFC 7162), `ENABLE` (RFC 5161), `LITERAL+` (RFC 7888), `ID` (RFC 2971), `SPECIAL-USE` (RFC 6154), `ESEARCH` (RFC 4731), `UTF8=ACCEPT` (RFC 6855), `UNSELECT` (RFC 3691), `QUOTA` (RFC 9208).
  - **POP3** (`src/pop3.r`): RFC 1939 (`APOP`, dot-unstuffing), `CAPA` + `[RESP-CODE]` (RFC 2449), `STLS` (RFC 2595), SASL `AUTH` (RFC 5034), `UTF8` (RFC 6856), `POP3S` (RFC 8314).

## Структура модулей

| Модуль | Ответственность |
|---|---|
| `src/core.r` | Коды ошибок, `MailBuf`, dot-stuffing/unstuffing, `mail_has_crlf`, транспорт `MailConn` (TCP, TLS 1.3, STARTTLS, mTLS, cert pinning, RFC 4978 DEFLATE) |
| `src/idna.r` | UTF-8 кодек, Punycode (RFC 3492), IDNA2008, IMAP Modified UTF-7 |
| `src/addr.r` | Парсер/форматтер адресов RFC 5322/6532, группы, комментарии, domain literals, `mailto:` (RFC 6068) |
| `src/header.r` | `MailHeaders`, folding/unfolding, RFC 2047 B/Q, RFC 2231, даты, `Message-ID`, `List-Unsubscribe` / `List-Id` / `Auto-Submitted` |
| `src/mime.r` | Quoted-Printable, Base64, `format=flowed; delsp=yes`, `Content-Type`/`Content-Disposition`, рекурсивный `MimeTree` |
| `src/message.r` | `MailBuilder`, `MailBuilt`, `MailParsed`, DSN (RFC 3464), MDN (RFC 8098), iCalendar, `mbox` (RFC 4155) |
| `src/sasl.r` | HMAC-MD5, `PLAIN`, `LOGIN`, `CRAM-MD5`, `DIGEST-MD5`, `SCRAM-SHA-256[-PLUS]`, `OAUTHBEARER`, `XOAUTH2`, `EXTERNAL`, `ANONYMOUS` |
| `src/rsa.r` | Pure-Rush BigInt (28-bit limbs) и RSASSA-PKCS1-v1_5 SHA-256 (PKCS#1 / SPKI / PKCS#8) |
| `src/auth_sec.r` | `MailDnsTable`, DKIM (Ed25519 + RSA-SHA256), ARC, SPF, DMARC, `Authentication-Results`, MTA-STS, TLS-RPT, S/MIME |
| `src/smtp.r` | Клиент `SmtpClient` и переиспользуемый сервер `SmtpServer` (ESMTP + LMTP) |
| `src/imap.r` | Клиент `ImapClient` (IMAP4rev1 / IMAP4rev2) |
| `src/pop3.r` | Клиент `Pop3Client` (POP3 / POP3S / STLS) |

## Защитные механизмы

- **Защита от header/command injection:** `mail_has_crlf` и `mail_headers_add` отвергают `CR`, `LF`, `NUL` в именах и не-свёрнутых значениях заголовков и SMTP-адресах (`mail_err_injection()`).
- **Защита от `STARTTLS` plaintext injection (RFC 3207 §4.2 / RFC 2595 §3.1):** `mail_conn_starttls` немедленно возвращает `mail_err_security()`, если после ответа `220`/`OK` в буфере оказались неожиданные открытые байты.
- **Стриппинг `Bcc`:** `mail_build` помещает `Bcc`-адреса только в `envelope_rcpts` и никогда не пишет их в заголовки письма.
- **Защита от MIME-бомб:** `mime_parse_tree` ограничивает вложенность (`depth <= 32`) и число частей (`count <= 512`), возвращая `mail_err_too_deep()`.
- **Constant-time проверки:** подписи DKIM/ARC `bh=`, RSA-PKCS#1 v1.5, SCRAM-SHA-256 `ServerSignature` и SHA-256 pinning сертификатов проверяются через `ct_eq_buf` / `ct_eq_str`.

## Быстрый старт

```rush
use mail

mut b = mail_builder_new()
let _f = mail_set_from(b, "Alice", "alice@example.com")
let _t = mail_add_to(b, "Bob", "bob@example.com")
let _s = mail_set_subject(b, "Привет из Rush!")
mail_set_text(b, "Plain text")
mail_set_html(b, "<p>HTML body</p>")
let built = mail_build(b)

mut opts = smtp_options_default("smtp.example.com", 587)
opts.tls_mode = mail_tls_starttls()
opts.username = "alice"
opts.password = "secret"
mut client = smtp_connect(opts)
let res = smtp_send(client, built)
let _q = smtp_quit(client)
```

## Проверка

```sh
make test-packages
build/rush --io --threads 8 tests/rush/test_std_packages.r -- build --aot
```
