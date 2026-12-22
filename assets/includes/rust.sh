#!/bin/bash

[[ "$ENABLE_CACHE" = "true" ]] || return 0

RUST_IMAGE_CARGO_HOME="$CARGO_HOME"
export CARGO_HOME="$CACHE_DIRECTORY/cargo"
export PATH="$PATH:$CARGO_HOME/bin"
# Per workspace, or two checkouts of one crate pass for each other.
export CARGO_BUILD_BUILD_DIR="$CACHE_DIRECTORY/cargo-build/{workspace-path-hash}"
export CARGO_INCREMENTAL="${CARGO_INCREMENTAL:-0}"

register_cache_dir cargo/registry "$CARGO_HOME/registry"
register_cache_dir cargo/build "$CACHE_DIRECTORY/cargo-build"

function seed_cargo_home() {
  local name
  mkdir -p "$CARGO_HOME"
  for name in config config.toml credentials credentials.toml; do
    rm -f "$CARGO_HOME/$name"
    [[ ! -f "$RUST_IMAGE_CARGO_HOME/$name" ]] || cp "$RUST_IMAGE_CARGO_HOME/$name" "$CARGO_HOME/$name"
  done
}

function remove_cargo_credentials() {
  rm -f "$CARGO_HOME/credentials.toml" "$CARGO_HOME/credentials"
}

# Cargo compares mtimes, so a checkout older than the cached build would pass for unchanged.
function refresh_rust_source_mtimes() {
  [[ -n "$(find "$PWD" -path "$CACHE_DIRECTORY" -prune -o -name Cargo.toml -print -quit)" ]] || return 0

  if ! find "$PWD" \( -path "$CACHE_DIRECTORY" -o -name .git \) -prune -o -type f -exec touch -c {} +; then
    error "Could not refresh file timestamps; clearing the cargo build cache so nothing stale is reused"
    rm -rf "$CACHE_DIRECTORY/cargo-build"
  fi
}

function set_rustup_profile() {
  [[ -f "$RUSTUP_HOME/settings.toml" ]] || rustup set profile minimal
}

register_initialize_callback seed_cargo_home
register_initialize_callback refresh_rust_source_mtimes
register_teardown_callback remove_cargo_credentials

# A toolchain installed by the hook lives in the image's RUSTUP_HOME, which then has to stay in use.
if [[ "$CACHE_RUST_TOOLCHAINS" = "true" && -z "$(ls -A "$RUSTUP_HOME/toolchains" 2>/dev/null)" ]]; then
  export RUSTUP_HOME="$CACHE_DIRECTORY/rustup"
  register_cache_dir rustup/toolchains "$RUSTUP_HOME/toolchains"
  register_initialize_callback set_rustup_profile
fi
