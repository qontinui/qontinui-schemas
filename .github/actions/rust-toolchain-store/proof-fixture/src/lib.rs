//! The fixture crate of the toolchain store's two-runner proof. It exists to
//! be built, tested, format-checked and linted by two jobs at once.

include!(concat!(env!("OUT_DIR"), "/generated.rs"));

/// Twice the constant the build script generated.
pub fn doubled() -> u32 {
    GENERATED * 2
}

#[cfg(test)]
mod tests {
    use super::doubled;

    #[test]
    fn the_build_script_output_is_compiled_in() {
        assert_eq!(doubled(), 84);
    }
}
