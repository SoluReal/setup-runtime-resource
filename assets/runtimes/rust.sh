#!/bin/bash

set -eo pipefail

chroot_dir="$1"
source "$ROOT_DIR/common.sh"

# renovate: datasource=github-tags depName=rust-lang/rustup
RUSTUP_VERSION=1.29.4

if runtime_is_requested_in_source rust; then
  if [[ -n "$rust_components" && -z "$rust_version" ]]; then
    error "rust.components needs rust.version; without it, list them in rust-toolchain.toml"
    exit 1
  fi

  export RUSTUP_HOME="$chroot_dir$RUSTUP_RUNTIME_DIR" CARGO_HOME="$chroot_dir$CARGO_RUNTIME_DIR"

  toolchain_args=(--default-toolchain "${rust_version:-none}")
  [[ -z "$rust_components" ]] || toolchain_args+=(--component "$rust_components")

  (
    installer_dir=$(mktemp -d)
    curl_retry -fsSL "https://static.rust-lang.org/rustup/archive/$RUSTUP_VERSION/$(uname -m)-unknown-linux-gnu/rustup-init" \
      -o "$installer_dir/rustup-init"
    chmod +x "$installer_dir/rustup-init"
    RUSTUP_INIT_SKIP_PATH_CHECK=yes retry "$installer_dir/rustup-init" -y --no-modify-path --profile minimal \
      "${toolchain_args[@]}"
    rm -rf "$installer_dir"
  ) &
  info_spinner "Installing rustup $RUSTUP_VERSION${rust_version:+ with Rust $rust_version}" "Rust installed" $!

  {
    echo "export RUSTUP_HOME=$RUSTUP_RUNTIME_DIR"
    echo "export CARGO_HOME=$CARGO_RUNTIME_DIR"
    echo "export PATH=$CARGO_RUNTIME_DIR/bin:\$PATH"
    # A baked toolchain lives in RUSTUP_HOME, so only an image without one can move it to the task cache.
    [[ -n "$rust_version" ]] || echo "export CACHE_RUST_TOOLCHAINS=true"
  } >> "$RUNTIME_BASHRC"

  if [[ -n "$rust_version" ]]; then
    resolved=$("$CARGO_HOME/bin/rustc" --version | awk '{print $2}')
    add_metadata "rust" "$resolved"
  else
    add_metadata "rustup" "$RUSTUP_VERSION"
  fi

  cp "$ROOT_DIR/includes/rust.sh" "$chroot_dir$RUNTIME_DIR/plugins/rust.sh"
fi
