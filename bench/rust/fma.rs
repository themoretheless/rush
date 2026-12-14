fn f(a: f64, b: f64, c: f64) -> f64 {
    a.mul_add(b, c)
}

fn main() {
    println!("{}", f(2.0, 3.0, 5.0));
}
