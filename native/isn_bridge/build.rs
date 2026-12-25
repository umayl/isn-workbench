// The WebAssembly module keeps its own stack in its linear memory, 1 MiB by default, and a read
// that needs more traps (design record Â§74: no depth cap, so a deeper expression is a host limit,
// never a different reading). A larger stack lets the browser read deeper before that limit; it
// changes no reading. The desktop library grows its stack itself and is built unchanged.
const WASM_STACK_BYTES: u32 = 4 * 1024 * 1024;

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("wasm32") {
        println!("cargo:rustc-link-arg-cdylib=-zstack-size={WASM_STACK_BYTES}");
    }
}
