//! Standard `Option<T>` and `Result<T, E>` sum types for explicit error handling with `?`.

/// # Optional Value (`Option<T>`)
///
/// Represents an optional value: either present (`Some(T)`) or absent (`None`).
///
/// ## Fields
/// - `None` — no value present
/// - `Some(T)` — contains a value of type `T`
enum Option<T> {
    None,
    Some(T)
}

/// Optional value methods on `Option<T>`.
impl<T> Option<T> {
    /// Returns `1` if `self` holds a `Some` value.
    ///
    /// ## Params
    /// - `self: Option<T>` — target option
    ///
    /// ## Returns
    /// - `int` — `1` if `Some`, `0` if `None`
    fn is_some(self) -> int {
        return match self {
            Option.Some(_) => 1,
            Option.None => 0
        }
    }

    /// Returns `1` if `self` is `None`.
    ///
    /// ## Params
    /// - `self: Option<T>` — target option
    ///
    /// ## Returns
    /// - `int` — `1` if `None`, `0` if `Some`
    fn is_none(self) -> int {
        return match self {
            Option.Some(_) => 0,
            Option.None => 1
        }
    }

    /// Extracts the contained `Some` value, or returns `fallback` when `None`.
    ///
    /// ## Params
    /// - `self: Option<T>` — target option
    /// - `fallback: T` — default value used if `self` is `None`
    ///
    /// ## Returns
    /// - `T` — inner value or `fallback`
    fn unwrap_or(self, fallback: T) -> T {
        return match self {
            Option.Some(v) => v,
            Option.None => fallback
        }
    }

    /// Extracts the contained `Some` value, or panics with `msg` when `None`.
    ///
    /// ## Params
    /// - `self: Option<T>` — target option
    /// - `msg: str` — panic diagnostic message if `None`
    ///
    /// ## Returns
    /// - `T` — contained value
    fn expect(self, msg: str) -> T {
        match self {
            Option.Some(v) => { return v },
            Option.None => { panic(msg) }
        }
        return self.expect(msg)
    }

    /// Extracts the contained `Some` value, panicking with a default message if `None`.
    ///
    /// ## Params
    /// - `self: Option<T>` — target option
    ///
    /// ## Returns
    /// - `T` — contained value
    fn unwrap(self) -> T {
        return self.expect("called Option.unwrap() on None")
    }
}

/// # Result Value (`Result<T, E>`)
///
/// Represents either success (`Ok(T)`) or recoverable failure (`Err(E)`), compatible with `?`.
///
/// ## Fields
/// - `Ok(T)` — success payload of type `T`
/// - `Err(E)` — error payload of type `E`
enum Result<T, E> {
    Ok(T),
    Err(E)
}

/// Recoverable error-handling methods on `Result<T, E>`.
impl<T, E> Result<T, E> {
    /// Returns `1` if `self` is `Ok`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    ///
    /// ## Returns
    /// - `int` — `1` if `Ok`, `0` if `Err`
    fn is_ok(self) -> int {
        return match self {
            Result.Ok(_) => 1,
            Result.Err(_) => 0
        }
    }

    /// Returns `1` if `self` is `Err`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    ///
    /// ## Returns
    /// - `int` — `1` if `Err`, `0` if `Ok`
    fn is_err(self) -> int {
        return match self {
            Result.Ok(_) => 0,
            Result.Err(_) => 1
        }
    }

    /// Extracts the `Ok` value, or returns `fallback` when `Err`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    /// - `fallback: T` — default value used if `self` is `Err`
    ///
    /// ## Returns
    /// - `T` — success payload or `fallback`
    fn unwrap_or(self, fallback: T) -> T {
        return match self {
            Result.Ok(v) => v,
            Result.Err(_) => fallback
        }
    }

    /// Extracts the `Err` error value, or returns `fallback` when `Ok`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    /// - `fallback: E` — default error value used if `self` is `Ok`
    ///
    /// ## Returns
    /// - `E` — error payload or `fallback`
    fn unwrap_err_or(self, fallback: E) -> E {
        return match self {
            Result.Ok(_) => fallback,
            Result.Err(e) => e
        }
    }

    /// Extracts the `Ok` value, or panics with `msg` when `Err`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    /// - `msg: str` — panic diagnostic message if `Err`
    ///
    /// ## Returns
    /// - `T` — success payload
    fn expect(self, msg: str) -> T {
        match self {
            Result.Ok(v) => { return v },
            Result.Err(_) => { panic(msg) }
        }
        return self.expect(msg)
    }

    /// Extracts the `Ok` value, panicking with a default message if `Err`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    ///
    /// ## Returns
    /// - `T` — success payload
    fn unwrap(self) -> T {
        return self.expect("called Result.unwrap() on Err")
    }

    /// Extracts the `Err` value, or panics with `msg` when `Ok`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    /// - `msg: str` — panic diagnostic message if `Ok`
    ///
    /// ## Returns
    /// - `E` — error payload
    fn expect_err(self, msg: str) -> E {
        match self {
            Result.Ok(_) => { panic(msg) },
            Result.Err(e) => { return e }
        }
        return self.expect_err(msg)
    }

    /// Extracts the `Err` value, panicking with a default message if `Ok`.
    ///
    /// ## Params
    /// - `self: Result<T, E>` — target result
    ///
    /// ## Returns
    /// - `E` — error payload
    fn unwrap_err(self) -> E {
        return self.expect_err("called Result.unwrap_err() on Ok")
    }
}

/// # Error Contract (`Error`)
///
/// Common trait for typed errors carried in `Result<T, dyn Error>`.
trait Error {
    /// Returns a short category identifier for this error (e.g. `"http"`, `"db"`).
    ///
    /// ## Params
    /// - `self` — error value
    ///
    /// ## Returns
    /// - `str` — category tag
    fn kind(self) -> str

    /// Returns a human-readable diagnostic description of the failure.
    ///
    /// ## Params
    /// - `self` — error value
    ///
    /// ## Returns
    /// - `str` — error message
    fn message(self) -> str

    /// Returns an optional numeric status/error code (defaults to `0`).
    ///
    /// ## Params
    /// - `self` — error value
    ///
    /// ## Returns
    /// - `int` — numeric error code or `0`
    fn code(self) -> int {
        return 0
    }
}

// ===========================================================================
// Free Generic Option / Result Combinators (#260)
// ===========================================================================

/// Converts `Option<T>` into `Result<T, E>`, mapping `None` to `Err(err)`.
pub fn opt_ok_or<T, E>(o: Option<T>, err: E) -> Result<T, E> {
    return match o {
        Option.Some(v) => Result.Ok(v),
        Option.None => Result.Err(err)
    }
}

/// Converts `Result<T, E>` into `Option<T>`, discarding the error value.
pub fn res_ok<T, E>(r: Result<T, E>) -> Option<T> {
    return match r {
        Result.Ok(v) => Option.Some(v),
        Result.Err(_) => Option.None
    }
}

/// Converts `Result<T, E>` into `Option<E>`, discarding the success value.
pub fn res_err<T, E>(r: Result<T, E>) -> Option<E> {
    return match r {
        Result.Ok(_) => Option.None,
        Result.Err(e) => Option.Some(e)
    }
}

/// Returns `a` if it is `Some`, otherwise returns `b`.
pub fn opt_or<T>(a: Option<T>, b: Option<T>) -> Option<T> {
    return match a {
        Option.Some(_) => a,
        Option.None => b
    }
}

/// Returns `a` if it is `Ok`, otherwise returns `b`.
pub fn res_or<T, E>(a: Result<T, E>, b: Result<T, E>) -> Result<T, E> {
    return match a {
        Result.Ok(_) => a,
        Result.Err(_) => b
    }
}

/// Returns `b` if `a` is `Some`, otherwise `None`.
pub fn opt_and<T, U>(a: Option<T>, b: Option<U>) -> Option<U> {
    return match a {
        Option.Some(_) => b,
        Option.None => Option.None
    }
}

/// Returns `b` if `a` is `Ok`, otherwise propagates `Err(e)`.
pub fn res_and<T, U, E>(a: Result<T, E>, b: Result<U, E>) -> Result<U, E> {
    return match a {
        Result.Ok(_) => b,
        Result.Err(e) => Result.Err(e)
    }
}
