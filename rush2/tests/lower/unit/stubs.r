// Stand-ins for decl.r in tests that make their declarations by hand
fn LANG_OPTION() -> int { return 1 }
fn LANG_RESULT() -> int { return 2 }
fn LANG_PARTIAL() -> int { return 48 }
fn LANG_ATOMIC() -> int { return 49 }
fn LANG_MUTEX() -> int { return 50 }
fn DF_RESOURCE() -> int { return 1 }
fn has_flag(f: Front, d: int, k: int) -> bool { return false }
fn lang_of(f: Front, k: int) -> int { if k < f.lang.n { return f.lang.d[k] } ; return 0 }
fn sig(mut f: Front, d: int) { f.de.state.d[d] = 2 }
