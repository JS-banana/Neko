#!/bin/bash
set -euo pipefail

export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
export CARGO_TARGET_DIR="$SRCROOT/.build/tokens"
# Rust panic locations can otherwise include the build user's home directory.
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=/home/build"$'\x1f'"--remap-path-prefix=$SRCROOT=/src"
slices=()
targets=()
for arch in $ARCHS; do
    case "$arch" in
        arm64) target=aarch64-apple-darwin ;;
        x86_64) target=x86_64-apple-darwin ;;
        *) echo "Unsupported CPU: $arch" >&2; exit 1 ;;
    esac
    cargo build --locked --release --manifest-path "$SRCROOT/Tokens/Cargo.toml" --target "$target"
    targets+=("$target")
    slices+=("$CARGO_TARGET_DIR/$target/release/neko-tokens")
done
xcrun lipo -create "${slices[@]}" -output "$BUILT_PRODUCTS_DIR/neko-tokens"
codesign --force --sign - --timestamp=none --options runtime "$BUILT_PRODUCTS_DIR/neko-tokens"

python3 -B scripts/tokens_notices.py "${targets[@]}" > "$BUILT_PRODUCTS_DIR/TokensNotices.txt"
