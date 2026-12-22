# A fixed path: the build cache is keyed on it.
work=/tmp/rust-toolchain
cp -r "$PROJECTS/rust" "$work"
rm -rf "$work/target"
cd "$work"
# The version the rust test bakes, so test-full has nothing to download here.
printf '[toolchain]\nchannel = "1.100.1"\n' > rust-toolchain.toml
rustc --version | assert_contains "rustc 1.100.1"
cargo run --locked | assert_contains "Hello from Rust 1!"
