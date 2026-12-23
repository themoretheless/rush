// Validating pass over a JSON document: recursive descent, no tree, a few totals.
// args: seed records reps
fn arg(i: usize) -> i64 {
    std::env::args().nth(i).expect("missing argument").parse().expect("integer argument")
}

/// Upper 31 bits of a 64-bit linear congruential generator, the same in every implementation.
struct Rng(u64);
impl Rng {
    fn next(&mut self) -> i64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 33) as i64
    }
}

use std::fmt::Write;

fn document(rng: &mut Rng, records: usize) -> String {
    let mut s = String::from("[");
    for i in 0..records {
        let (a, b, c) = (rng.next(), rng.next(), rng.next());
        let comma = if i == 0 { "" } else { "," };
        write!(
            s,
            "{comma}\n  {{\"id\": {a}, \"name\": \"user {b}\", \"score\": -{}.{}, \"tags\": [\"a{}\", \"say \\\"hi\\\"\"], \"active\": {}, \"parent\": null}}",
            c & 1023,
            c & 7,
            c & 63,
            c & 8 == 0,
        )
        .expect("memory");
    }
    s.push_str("\n]\n");
    s
}

#[derive(Debug)]
struct Error(#[allow(dead_code)] usize);

#[derive(Default)]
struct Totals {
    nodes: i64,
    text: i64,
    digits: i64,
}

struct Scanner<'a> {
    text: &'a [u8],
    at: usize,
    totals: Totals,
}

impl Scanner<'_> {
    fn peek(&self) -> u8 {
        self.text.get(self.at).copied().unwrap_or(0)
    }

    fn skip_space(&mut self) -> u8 {
        while matches!(self.peek(), b' ' | b'\n' | b'\r' | b'\t') {
            self.at += 1;
        }
        self.peek()
    }

    fn expect(&mut self, b: u8) -> Result<(), Error> {
        if self.skip_space() != b {
            return Err(Error(self.at));
        }
        self.at += 1;
        Ok(())
    }

    /// Items separated by commas up to `close`; the opening bracket is already consumed.
    fn list(&mut self, close: u8, item: fn(&mut Self) -> Result<(), Error>) -> Result<(), Error> {
        if self.skip_space() == close {
            self.at += 1;
            return Ok(());
        }
        loop {
            item(self)?;
            match self.skip_space() {
                b',' => self.at += 1,
                b if b == close => {
                    self.at += 1;
                    return Ok(());
                }
                _ => return Err(Error(self.at)),
            }
        }
    }

    fn member(&mut self) -> Result<(), Error> {
        self.expect(b'"')?;
        self.string()?;
        self.expect(b':')?;
        self.value()
    }

    fn value(&mut self) -> Result<(), Error> {
        let first = self.skip_space();
        self.totals.nodes += 1;
        self.at += 1;
        match first {
            b'{' => self.list(b'}', Self::member),
            b'[' => self.list(b']', Self::value),
            b'"' => self.string(),
            b'-' | b'0'..=b'9' => self.number(first),
            b't' => self.word(b"rue"),
            b'f' => self.word(b"alse"),
            b'n' => self.word(b"ull"),
            _ => Err(Error(self.at)),
        }
    }

    fn string(&mut self) -> Result<(), Error> {
        let start = self.at;
        loop {
            match self.peek() {
                b'"' => break,
                b'\\' => self.at += 2,
                0..0x20 => return Err(Error(self.at)),
                _ => self.at += 1,
            }
        }
        self.totals.text += (self.at - start) as i64;
        self.at += 1;
        Ok(())
    }

    fn number(&mut self, first: u8) -> Result<(), Error> {
        let mut v = if first == b'-' { 0 } else { i64::from(first - b'0') };
        loop {
            match self.peek() {
                d @ b'0'..=b'9' => v = v * 10 + i64::from(d - b'0'),
                b'.' => {}
                _ => break,
            }
            self.at += 1;
        }
        self.totals.digits += if first == b'-' { -v } else { v };
        Ok(())
    }

    fn word(&mut self, rest: &[u8]) -> Result<(), Error> {
        if !self.text[self.at..].starts_with(rest) {
            return Err(Error(self.at));
        }
        self.at += rest.len();
        Ok(())
    }
}

#[inline(never)]
fn scan(text: &str) -> Result<Totals, Error> {
    let mut s = Scanner { text: text.as_bytes(), at: 0, totals: Totals::default() };
    s.value()?;
    s.skip_space();
    if s.at == text.len() { Ok(s.totals) } else { Err(Error(s.at)) }
}

fn main() {
    let (seed, records, reps) = (arg(1) as u64, arg(2) as usize, arg(3));
    let mut rng = Rng(seed);
    let mut text = document(&mut rng, records);
    let mut h = text.len() as i64;
    for _ in 0..reps {
        let t = scan(&text).expect("valid document");
        h = h.wrapping_mul(31).wrapping_add(t.nodes * 7 + t.text * 3 + t.digits);
        text.push(if h & 1 == 0 { ' ' } else { '\n' });
    }
    println!("{h}");
}
