fn main() {
    let archive =
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../build/librush_asm.a");
    println!("cargo:rerun-if-changed={}", archive.display());
    // An adjacent dylib deliberately hides the SIMD and channel symbols.
    println!("cargo:rustc-link-arg={}", archive.display());
}
