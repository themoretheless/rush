# `mail` — Продвинутый pure-Rush почтовый пакет с полной поддержкой RFC

`packages/mail` — модульный пакет из 15 подмодулей для Rush 0.1.0, реализующий полный стек стандартов электронной почты поверх `crypto`, `encoding`, `compress`, `time` и `uuid`:

- **Формат сообщений, заголовки и интернационализация:** RFC 5322 (включая §4.3 `obs-zone`: `UT`, `GMT`, `EST`/`EDT`/`CST`/`CDT`/`MST`/`MDT`/`PST`/`PDT`, военные зоны `A–Z`), RFC 6530/6532 (UTF-8 email), RFC 2047 (`B`/`Q` encoded-words), RFC 2231 (продолжения и UTF-8 имена файлов), RFC 3492 (Punycode), IDNA2008 (RFC 5890–5895), RFC 3501 §5.1.3 (IMAP Modified UTF-7), RFC 6068 (`mailto:`), RFC 2369 / RFC 8058 (`List-Unsubscribe=One-Click`), RFC 2919 (`List-Id`), RFC 3834 (`Auto-Submitted`).
- **MIME и вложения:** RFC 2045–2049 (`quoted-printable`, `base64`, рекурсивный парсер `MimeTree` с защитой от MIME-бомб), RFC 2183 (`Content-Disposition`), RFC 3676 (`format=flowed; delsp=yes`), RFC 3464 (DSN), RFC 8098 (MDN), `text/calendar` (iCalendar), RFC 4155 (`mbox` с `>From ` экранированием).
- **Аутентификация SASL (RFC 4422):** `PLAIN` (RFC 4616), `LOGIN`, `CRAM-MD5` (RFC 2195), `DIGEST-MD5` (RFC 2831), `SCRAM-SHA-256` и `SCRAM-SHA-256-PLUS` (RFC 5802 / RFC 7677 / RFC 5929 `tls-server-end-point`), `OAUTHBEARER` (RFC 7628), `XOAUTH2`, `EXTERNAL`, `ANONYMOUS` + автоматический выбор лучшего механизма.
- **Криптография и защита почты:**
  - DKIM `ed25519-sha256` (RFC 8463) и `rsa-sha256` (RFC 6376 / RFC 8301 на pure-Rush BigInt), мульти-подписной верификатор `dkim_verify_count` / `dkim_verify_all`.
  - ARC (RFC 8617 цепочка хопов).
  - SPF (RFC 7208): `ip4`/`ip6` CIDR, `a`/`mx` с dual-CIDR (`/v4//v6`), `ptr` с forward-confirmed проверкой, `include`, `redirect`, `exists`, полный макро-экспандер (`%{d2}`, `%{d2r}`, кастомные разделители `%{l+}`, uppercase percent-encoding `%{S}`), строгий лимит 10 DNS-лукапов.
  - DMARC (RFC 7489): strict/relaxed alignment, `sp`, `fo`, `pct`-сэмплирование (`dmarc_evaluate_sampled`), BIMI (`v=BIMI1; l=...; a=...`).
  - `Authentication-Results` (RFC 8601), MTA-STS (RFC 8461 с wildcard MX), TLS-RPT (RFC 8460), S/MIME `multipart/signed` (RFC 1847 / RFC 8551).
- **Протоколы транспорта и доступа:**
  - **SMTP / ESMTP / Submission / SMTPS / LMTP** (`src/smtp.r`): клиент и переиспользуемый сервер (`SmtpServer`) с `STARTTLS` (RFC 3207), `AUTH` (RFC 4954), `SIZE` (RFC 1870), `8BITMIME` (RFC 6152), `SMTPUTF8` (RFC 6531), `PIPELINING` (RFC 2920), `CHUNKING/BDAT` (RFC 3030), `DSN` (`RET`, `ENVID`, `NOTIFY`, `ORCPT=rfc822;...`, RFC 3461), `ENHANCEDSTATUSCODES` (RFC 3463/2034), `REQUIRETLS` (RFC 8689), `MT-PRIORITY` (RFC 6710), `DELIVERBY` (RFC 2852), `VRFY`, `EXPN`, `HELP`, `LMTP` (RFC 2033).
  - **IMAP4rev1 / IMAP4rev2** (`src/imap.r`): `STARTTLS` (RFC 2595), `SASL-IR` (RFC 4959), полный SASL (включая `LOGIN`, `DIGEST-MD5`, `SCRAM-SHA-256-PLUS`), структурированные парсеры `ENVELOPE`, `BODYSTRUCTURE` и `NAMESPACE`, `IDLE` (RFC 2177), `MOVE` (RFC 6851), `UIDPLUS` (RFC 4315), `COMPRESS=DEFLATE` (RFC 4978 с совместимым с zlib/Dovecot/Gmail `Z_SYNC_FLUSH` `00 00 ff ff`), `CONDSTORE`/`QRESYNC` (RFC 7162), `ENABLE` (RFC 5161), `LITERAL+` (RFC 7888), `ID` (RFC 2971), `SPECIAL-USE` (RFC 6154), `LIST-STATUS` (RFC 5819), `ESEARCH` (RFC 4731), `SORT`/`THREAD` (RFC 5256), `UTF8=ACCEPT` + `UTF8 (~{n})` `APPEND` (RFC 6855), `UNSELECT` (RFC 3691), `STATUS`, `SUBSCRIBE`/`UNSUBSCRIBE`, `GETQUOTA`/`GETQUOTAROOT` (RFC 9208), non-UID обёртки (`imap_fetch`, `imap_search`, `imap_store`, `imap_copy`, `imap_move`).
  - **POP3** (`src/pop3.r`): RFC 1939 (`APOP`, dot-unstuffing), `CAPA` + `[RESP-CODE]` (RFC 2449), `STLS` (RFC 2595), полный RFC 5034 SASL (`PLAIN`, `LOGIN`, `CRAM-MD5`, `DIGEST-MD5`, `SCRAM-SHA-256[-PLUS]`, `OAUTHBEARER`, `XOAUTH2`, `EXTERNAL`), `LIST <n>`, `UIDL <n>`, `UTF8` (RFC 6856), `POP3S` (RFC 8314).
- **Локальное хранилище, фильтрация и современные протоколы:**
  - **Maildir** (`src/storage.r`): `cur/`, `new/`, `tmp/`, атомарная доставка (`tmp` → `fsync` → `rename` в `new`), сортировка и управление флагами (`:2,DFPRST`).
  - **Sieve (RFC 5228 / 5232) и ManageSieve (RFC 5804)** (`src/sieve.r`): полный интерпретатор правил (`require`, `if`/`elsif`/`else`, `allof`/`anyof`/`not`, `header`, `address`, `envelope` с `:is`/`:contains`/`:matches`, `size :over|:under` с `K`/`M`/`G`, `exists`, `keep`/`discard`/`fileinto`/`redirect`/`reject`/`addflag`/`setflag`/`stop`) + TLS-клиент ManageSieve (`STARTTLS`, `AUTHENTICATE`, `PUTSCRIPT`, `CHECKSCRIPT`, `GETSCRIPT`, `LISTSCRIPTS`, `SETACTIVE`, `DELETESCRIPT`, `HAVESPACE`, `LOGOUT`).
  - **JMAP Core & Mail (RFC 8620 / RFC 8621)** (`src/jmap.r`): парсинг сессии `/.well-known/jmap`, батч-запросы с `#ids` back-references (`Mailbox/get`, `Email/query`, `Email/get`, `Email/set`, `EmailSubmission/set`, `*/changes`), HTTP/1.1 + TLS 1.3 клиент (`Content-Length` + `chunked`).

## Структура модулей

| Модуль | Ответственность |
|---|---|
| `src/core.r` | Коды ошибок, `MailBuf`, dot-stuffing/unstuffing, `mail_has_crlf`, `MailConn` (TCP, TLS 1.3, STARTTLS, mTLS, cert pinning, RFC 4978 `Z_SYNC_FLUSH` DEFLATE) |
| `src/idna.r` | UTF-8 кодек, Punycode (RFC 3492), IDNA2008, IMAP Modified UTF-7 |
| `src/addr.r` | Парсер/форматтер адресов RFC 5322/6532, группы, комментарии, domain literals, `mailto:` (RFC 6068) |
| `src/header.r` | `MailHeaders`, folding/unfolding, RFC 2047 B/Q, RFC 2231, даты (вкл. `obs-zone`), `Message-ID`, `List-Unsubscribe` / `List-Id` / `Auto-Submitted` |
| `src/mime.r` | Quoted-Printable, Base64, `format=flowed; delsp=yes`, `Content-Type`/`Content-Disposition`, рекурсивный `MimeTree` |
| `src/message.r` | `MailBuilder`, `MailBuilt`, `MailParsed`, DSN (RFC 3464), MDN (RFC 8098), iCalendar, `mbox` (RFC 4155) |
| `src/sasl.r` | HMAC-MD5, `PLAIN`, `LOGIN`, `CRAM-MD5`, `DIGEST-MD5`, `SCRAM-SHA-256[-PLUS]`, `OAUTHBEARER`, `XOAUTH2`, `EXTERNAL`, `ANONYMOUS` |
| `src/rsa.r` | Pure-Rush BigInt (28-bit limbs) и RSASSA-PKCS1-v1_5 SHA-256 (PKCS#1 / SPKI / PKCS#8) |
| `src/auth_sec.r` | `MailDnsTable`, DKIM (Ed25519 + RSA-SHA256, multi-sig), ARC, SPF (dual-CIDR, PTR, макросы), DMARC (`pct`/`fo`), BIMI, `Authentication-Results`, MTA-STS, TLS-RPT, S/MIME |
| `src/smtp.r` | Клиент `SmtpClient` и сервер `SmtpServer` (ESMTP + LMTP + `EXPN`/`HELP`/`ORCPT=`) |
| `src/imap.r` | Клиент `ImapClient` (IMAP4rev1/rev2 + `ENVELOPE`/`BODYSTRUCTURE`/`NAMESPACE`/SORT/THREAD/STATUS/LIST-STATUS/UTF8 APPEND) |
| `src/pop3.r` | Клиент `Pop3Client` (POP3/POP3S/STLS + полный RFC 5034 SASL + `LIST <n>`/`UIDL <n>`) |
| `src/storage.r` | Локальное хранилище Maildir (`cur/`, `new/`, `tmp/`, атомарная доставка, флаги) |
| `src/sieve.r` | Интерпретатор Sieve (RFC 5228/5232) и клиент ManageSieve (RFC 5804) |
| `src/jmap.r` | Клиент JMAP Core & Mail (RFC 8620/8621) поверх HTTP/1.1 + TLS 1.3 |

## Защитные механизмы

- **Header/command injection:** `mail_has_crlf` и `mail_headers_add` отвергают `CR`, `LF`, `NUL` (`mail_err_injection()`).
- **`STARTTLS` plaintext injection (RFC 3207 §4.2 / RFC 2595 §3.1):** `mail_conn_starttls` отвергает апгрейд (`mail_err_security()`), если после `220`/`OK` в буфере остались открытые байты.
- **Стриппинг `Bcc`:** `Bcc` попадает только в `envelope_rcpts` и никогда не пишется в заголовки письма.
- **Защита от MIME-бомб:** `mime_parse_tree` ограничивает глубину (`depth <= 32`) и число частей (`count <= 512`).
- **Constant-time проверки:** `bh=`, RSA-PKCS#1 v1.5, SCRAM-SHA-256 `ServerSignature` и SHA-256 cert pinning проверяются через `ct_eq_buf` / `ct_eq_str`.

## Проверка

```sh
build/rush pkg --manifest-dir packages/mail --cache-dir /tmp/rush_mail_cache bundle --emit-program /tmp/mail_lib.r
cat /tmp/mail_lib.r packages/mail/tests/test.r > /tmp/mail_test.r
build/rush --io --threads 4 /tmp/mail_test.r
```
