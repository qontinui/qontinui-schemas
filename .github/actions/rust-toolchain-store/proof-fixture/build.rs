//! Writes one constant for the library to include, so the build needs the
//! toolchain to compile and run a host program before it compiles the crate.

use std::{env, fs, path::Path};

fn main() {
    let out_dir = env::var_os("OUT_DIR").expect("cargo sets OUT_DIR for a build script");
    fs::write(
        Path::new(&out_dir).join("generated.rs"),
        "pub const GENERATED: u32 = 42;\n",
    )
    .expect("the build script can write into OUT_DIR");
    println!("cargo:rerun-if-changed=build.rs");
}
