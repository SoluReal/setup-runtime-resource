rustc --version | assert_contains "rustc 1.100.1"
cargo clippy --version | assert_contains "clippy"
cargo fmt --version | assert_contains "rustfmt"

# Built in place: the second run gets the same checkout, older than the cached artifacts, and must still compile it.
cd "$PROJECTS/rust"
output="$(cargo test --locked 2>&1)" || { echo "$output"; exit 1; }
echo "$output"
echo "$output" | assert_contains "Compiling rust-demo"
echo "$output" | assert_contains "test result: ok. 1 passed"

# Only intermediates move to the cache; binaries stay where a task expects them.
cargo build --locked
./target/debug/rust-demo | assert_contains "Hello from Rust 1!"

# Two checkouts of one crate in the same task must not share build output.
work="$(mktemp -d)"
cp -r . "$work/base"
cp -r . "$work/change"
rm -rf "$work/base/target" "$work/change/target"
sed -i 's/Hello from Rust {}!/Hello again from Rust {}!/' "$work/change/src/main.rs"
(cd "$work/base" && cargo run --locked | assert_contains "Hello from Rust 1!")
(cd "$work/change" && cargo run --locked | assert_contains "Hello again from Rust 1!")
