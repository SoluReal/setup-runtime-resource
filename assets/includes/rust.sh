#!/bin/bash

if [[ "$ENABLE_CACHE" = "true" ]]; then
  # What the image's CARGO_HOME holds (e.g. written by the hook), seeded into the cached one at task start.
  RUST_IMAGE_CARGO_HOME="$CARGO_HOME"
  export CARGO_HOME="$CACHE_DIRECTORY/cargo"
  # The rustup proxies stay on the image path; this adds what a task `cargo install`s.
  export PATH="$PATH:$CARGO_HOME/bin"
  # Intermediates only, so binaries stay in ./target. Needs Cargo 1.91; older ones ignore it.
  # Per workspace: two checkouts sharing a directory would pass for each other.
  export CARGO_BUILD_BUILD_DIR="$CACHE_DIRECTORY/cargo-build/{workspace-path-hash}"
  # Incremental data is large and of little use between builds.
  export CARGO_INCREMENTAL="${CARGO_INCREMENTAL:-0}"

  register_cache_dir cargo/registry "$CARGO_HOME/registry"
  register_cache_dir cargo/build "$CACHE_DIRECTORY/cargo-build"

  # A toolchain the hook installed lives in the image, so RUSTUP_HOME has to stay there too.
  RUST_TOOLCHAINS_CACHED=false
  if [[ "$CACHE_RUST_TOOLCHAINS" = "true" && -z "$(ls -A "$RUSTUP_HOME/toolchains" 2>/dev/null)" ]]; then
    RUST_TOOLCHAINS_CACHED=true
    export RUSTUP_HOME="$CACHE_DIRECTORY/rustup"
    register_cache_dir rustup/toolchains "$RUSTUP_HOME/toolchains"
  fi
fi

# Credentials must not outlive the build in the worker's cache.
function remove_cargo_credentials() {
  rm -f "$CARGO_HOME/credentials.toml" "$CARGO_HOME/credentials"
}

function seed_cargo_home() {
  [[ "$ENABLE_CACHE" = "true" ]] || return 0

  local name
  mkdir -p "$CARGO_HOME"
  for name in config config.toml credentials credentials.toml; do
    rm -f "$CARGO_HOME/$name"
    [[ ! -f "$RUST_IMAGE_CARGO_HOME/$name" ]] || cp "$RUST_IMAGE_CARGO_HOME/$name" "$CARGO_HOME/$name"
  done
}

# Cargo compares mtimes: a checkout Concourse fetched before the cached build would pass for unchanged.
# Everything, because sources can live anywhere (`include_str!`, `rerun-if-changed`, path dependencies).
function refresh_rust_source_mtimes() {
  [[ "$ENABLE_CACHE" = "true" ]] || return 0
  [[ -n "$(find "$PWD" -path "$CACHE_DIRECTORY" -prune -o -name Cargo.toml -print -quit)" ]] || return 0

  if ! find "$PWD" \( -path "$CACHE_DIRECTORY" -o -name .git \) -prune -o -type f -exec touch -c {} +; then
    error "Could not refresh file timestamps; clearing the cargo build cache so nothing stale is reused"
    rm -rf "$CACHE_DIRECTORY/cargo-build"
  fi
}

function set_rustup_profile() {
  [[ "$RUST_TOOLCHAINS_CACHED" = "true" ]] || return 0

  # An empty RUSTUP_HOME would default to the full profile, docs included.
  [[ -f "$RUSTUP_HOME/settings.toml" ]] || rustup set profile minimal
}

register_initialize_callback seed_cargo_home
register_initialize_callback refresh_rust_source_mtimes
register_initialize_callback set_rustup_profile
[[ "$ENABLE_CACHE" != "true" ]] || register_teardown_callback remove_cargo_credentials
