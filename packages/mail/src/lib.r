// mail — Advanced RFC-Complete Pure-Rush Email Suite (Message, MIME, IDNA, SASL, DKIM/ARC/SPF/DMARC, SMTP/LMTP, IMAP4rev1/rev2, POP3)

use crypto
use encoding
use compress
use time
use uuid

pub mod core
pub mod idna
pub mod addr
pub mod header
pub mod mime
pub mod message
pub mod sasl
pub mod rsa
pub mod auth_sec
pub mod smtp
pub mod imap
pub mod pop3
pub mod storage
pub mod sieve
pub mod jmap
