//! The static API has a single owner per stateful JIT program.
use std::{ffi::c_void, ptr::NonNull, thread};

unsafe extern "C" {
    fn rush_asm_session_new(src: *const u8, len: usize) -> *mut c_void;
    fn rush_asm_session_run(handle: *mut c_void, input: i64, out: *mut i64) -> i32;
    fn rush_asm_session_run_str(handle: *mut c_void, key: *const Text, out: *mut i64) -> i32;
    fn rush_asm_session_free(handle: *mut c_void);
}

#[repr(C)]
struct Text {
    len: u64,
    bytes: [u8; 8],
}

struct Session(NonNull<c_void>);

impl Session {
    fn new(source: &str) -> Option<Self> {
        // SAFETY: the JIT consumes the source slice before returning.
        let handle = unsafe { rush_asm_session_new(source.as_ptr(), source.len()) };
        NonNull::new(handle).map(Self)
    }

    fn run(&mut self, input: i64) -> i64 {
        let mut out = i64::MIN;
        // SAFETY: the handle is live and exclusively borrowed. The result
        // is a full, writable, aligned i64 outside the JIT's two regions.
        let rc = unsafe { rush_asm_session_run(self.0.as_ptr(), input, &mut out) };
        assert_eq!(rc, 0);
        out
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        // SAFETY: we own this session and there is no query in flight.
        unsafe { rush_asm_session_free(self.0.as_ptr()) }
    }
}

#[test]
fn each_run_executes_the_query_with_its_own_input() {
    let mut s = Session::new("fn init() { 11 } fn query(x,y) { x + y }").unwrap();
    for value in [0, 5, -11, i64::MAX, i64::MIN, 7, 0] {
        assert_eq!(s.run(value), value.wrapping_add(11));
    }
    let mut s =
        Session::new("fn init() { 1.5 } fn query(x,y) { if x+y > 2.0 { return 1 }; return 0 }")
            .unwrap();
    assert_eq!([s.run(0), s.run(1)], [0, 1]);
}

const COUNTER: &str = r#"
struct Store { counter: i64_buf, text: u8_buf }
fn init() -> Store {
    mut x = i64_buf(3)
    x[1] = 17
    mut text = u8_buf(6)
    u8_write_str(text,0,"active")
    return Store { counter:x, text:text }
}
fn query(mut store, delta) -> int {
    mut a = store.counter
    mut b = i64_buf(16)
    if b[0] != 0 || b[15] != 0 { return -1 }
    b[0] = 1
    b[15] = 1
    if u8_eq(store.text,0,6,"active") == 0 { return -2 }
    a[1] += delta
    return a[1]
}
"#;

#[test]
fn sessions_remain_independent_across_ordinary_executions() {
    let source = String::from(COUNTER);
    let mut a = Session::new(&source).unwrap();
    drop(source); // Literals must outlive the original source buffer.
    let mut b = Session::new(COUNTER).unwrap();
    let normal = super::engine::Program::compile("mut t=i64_buf(16); t[0]+=3; t[0]");
    for n in 1..=128 {
        assert_eq!(a.run(1), 17 + n);
        assert_eq!(normal.run(0), 3);
        assert_eq!(b.run(2), 17 + 2 * n);
    }
    drop(a);
    assert_eq!(b.run(0), 273);
}

#[test]
fn state_and_scratch_both_survive_overflow_then_reset_independently() {
    let mut s = Session::new(
        r#"
        fn init() {
            mut state=i64_buf(140000)
            state[139999]=55
            return state
        }
        fn query(mut state,k) {
            mut first=i64_buf(32764)
            mut big=i64_buf(140000)
            mut last=i64_buf(32764)
            if len(big)!=140000 || len(first)!=32764 || len(last)!=32764 { return -1 }
            if first[32763]!=0 || big[139999]!=0 || last[0]!=0 { return -2 }
            first[32763]=8
            big[139999]=k
            last[0]=3
            state[139999]+=1
            return state[139999]+first[32763]+big[139999]+last[0]
        }
    "#,
    )
    .unwrap();
    for n in 1..=16 {
        assert_eq!(s.run(n), 66 + 2 * n);
    }
}

#[test]
fn independent_sessions_can_run_on_different_threads() {
    let start = std::sync::Barrier::new(4);
    thread::scope(|scope| {
        for k in 1..=4 {
            let barrier = &start;
            scope.spawn(move || {
                barrier.wait();
                let mut s = Session::new(COUNTER).unwrap();
                for n in 1..=2048 {
                    assert_eq!(s.run(k), 17 + k * n);
                }
            });
        }
    });
}

#[cfg(target_arch = "aarch64")]
#[test]
fn invalid_entries_and_group_operations_are_rejected() {
    for source in [
        "",
        "1",
        "fn init() { 0 }",
        "fn query(s,x) { x }",
        "fn init(a) { a } fn query(s,x) { x }",
        "fn init() { } fn query(s,x) { x }",
        "fn init() { i64_buf(2) } fn query(s,x) { ; }",
        "fn f(a) { } fn init() { 0 } fn query(s,x) { f(x) }",
        "fn init() { 0 } fn query(s) { 1 }",
        "fn init() { 0 } fn query(s,x,z) { 1 }",
        "fn init() { 0 } fn query(s,x: i64_buf) { 1 }",
        "fn init() { 0 } fn query(s: str,x) { 1 }",
        "fn init() { 0 } fn query(s,x: str) { return x }",
        "fn init() { 0 } fn query(s,x) { i64_buf(1) }",
        "fn init() { 0 } fn query(s,x) { 1.0 }",
        "fn init() { 0 } fn query(s,x) { x } 123",
        "fn init() { 0 } fn init() { 1 } fn query(s,x) { s }",
        "fn init() { 0 } fn query(s,x) { 1 } fn query(s,x) { 2 }",
        "fn init() { chan(2) } fn query(s,x) { 1 }",
        "fn init() { 0 } fn query(s,x) { let ch=chan(2); return 1 }",
        "fn init() { 0 } async fn query(s,x) { 0 }",
        "fn init() { 0 } fn f(x) { x } fn query(s,x) { let t=spawn f(x); return await t }",
        "fn init() { 0 } fn query(s,x) { return x[0] }",
        "fn init() { 0 } fn query(s,x) { return len(x) }",
        "fn init() { 0 } fn query(s,x: str) { u8_count_records(s,1,0,x) }",
        "fn init() { u8_buf(4) } fn query(s,x) { u8_count_records(s,4,0,x) }",
        "fn init() { u8_buf(4) } fn query(s,x: str) { u8_count_records(s,4,x) }",
        "fn init() { u8_buf(4) } fn query(s,x) { let t=i64_buf(8); u8_gram_add(s,0,4,2,0,t,t,x) }",
        "fn init() { u8_buf(4) } fn query(s,x) { let t=i64_buf(8); u8_gram_add(s,0,4,2,0,t,x,t) }",
        "fn init() { u8_buf(4) } fn query(s,x) { let t=i64_buf(8); u8_gram_add(s,0,4,2,0,s,t,t) }",
        "fn init() { 0 } fn query(s,x) { buf_fill(x,7); return 1 }",
        "fn init() { i64_buf(2) } fn query(s,x) { buf_fill(s,i64_buf(2)); return x }",
        "fn init() { 0 } fn query(s,x) { if x==0 { return 3 }; i64_buf(1) }",
        "fn init() { i64_buf(2) } fn query(s,x) { s[0]=i64_buf(3); return 0 }",
        "fn init() { i64_buf(2) } fn query(s,x) { s[x+1]=i64_buf(3); return 0 }",
        "fn init() { 0 } fn query(s,x) { if x==0 { return i64_buf(1) }; return 1 }",
    ] {
        assert!(Session::new(source).is_none(), "accepted {source}");
    }
}

#[cfg(target_arch = "aarch64")]
#[test]
fn session_return_branches_must_all_fit_in_the_patch_table() {
    let source = |n: usize| {
        let mut src = String::from("fn init() { 0 } fn query(s,x) { ");
        for k in 0..n {
            src.push_str(&format!("if x=={k} {{ return {k} }}; "));
        }
        src.push_str("return -1 }");
        src
    };
    // The final fallback return also needs one relocation slot.
    const MAX_RETURNS: usize = 128;
    for cases in [31, 32, MAX_RETURNS - 1] {
        let mut s = Session::new(&source(cases)).unwrap();
        for i in 0..cases as i64 {
            assert_eq!(s.run(i), i);
        }
        assert_eq!(s.run(cases as i64), -1);
    }
    assert!(Session::new(&source(MAX_RETURNS)).is_none());
}

#[test]
fn null_arguments_fail_without_updates() {
    let mut s = Session::new(COUNTER).unwrap();
    let mut out = 123;
    // SAFETY: the API explicitly checks null pointers before use.
    unsafe {
        assert!(rush_asm_session_new(std::ptr::null(), 1).is_null());
        assert_eq!(rush_asm_session_run(std::ptr::null_mut(), 1, &mut out), -1);
        assert_eq!(
            rush_asm_session_run(s.0.as_ptr(), 1, std::ptr::null_mut()),
            -1
        );
        rush_asm_session_free(std::ptr::null_mut());
    }
    assert_eq!(out, 123);
    assert_eq!(s.run(0), 17);
}

#[test]
fn string_keys_are_borrowed_only_during_each_call() {
    let s = Session::new(
        r#"
        fn init() { return u8_buf(8) }
        fn query(mut data, key: str) {
            let n=u8_write_str(data,0,key)
            if n!=len(key) || u8_eq(data,0,n,key)==0 { return -1 }
            return n*1000+data[0]
        }
    "#,
    )
    .unwrap();
    let numbers = Session::new("fn init() { 0 } fn query(s,x) { x }").unwrap();
    let mut out = -100;
    let mut key = Text {
        len: 0,
        bytes: [0; 8],
    };
    // SAFETY: live sessions and aligned buffers. Invalid kinds and null keys
    // must be rejected before any application code reads inputs or writes out.
    unsafe {
        assert_eq!(rush_asm_session_run(s.0.as_ptr(), 1, &mut out), -1);
        assert_eq!(
            rush_asm_session_run_str(numbers.0.as_ptr(), &key, &mut out),
            -1
        );
        assert_eq!(
            rush_asm_session_run_str(s.0.as_ptr(), std::ptr::null(), &mut out),
            -1
        );
        assert_eq!(out, -100);
        assert_eq!(rush_asm_session_run_str(s.0.as_ptr(), &key, &mut out), 0);
        assert_eq!(out, 0);
    }
    for bytes in [&b"d-20"[..], b"a", b"b\0c", "я".as_bytes(), b"12345678"] {
        key.len = bytes.len() as u64;
        key.bytes[..bytes.len()].copy_from_slice(bytes);
        // SAFETY: the entire key and its declared length are valid until return.
        let rc = unsafe { rush_asm_session_run_str(s.0.as_ptr(), &key, &mut out) };
        assert_eq!(rc, 0);
        assert_eq!(out, key.len as i64 * 1000 + bytes[0] as i64);
        assert_eq!(&key.bytes[..bytes.len()], bytes);
    }
}
