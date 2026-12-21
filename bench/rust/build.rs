fn main() {
    let arch = std::env::var("CARGO_CFG_TARGET_ARCH").unwrap_or_default();
    let rel = if arch == "x86_64" {
        "../../build/x86_64/librush_asm.a"
    } else {
        "../../build/librush_asm.a"
    };
    let archive = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(rel);
    println!("cargo:rerun-if-env-changed=CARGO_CFG_TARGET_ARCH");
    println!("cargo:rerun-if-changed={}", archive.display());
    // An adjacent dylib deliberately hides the SIMD and channel symbols.
    println!("cargo:rustc-link-arg={}", archive.display());
}
