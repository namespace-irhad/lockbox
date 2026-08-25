#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

cargo build -p lockbox_ffi --release

out="$root/macos/Lockbox/Support"
mkdir -p "$out"

cargo run -p lockbox_ffi --bin uniffi-bindgen -- generate \
  --library "$root/target/release/liblockbox_ffi.dylib" \
  --language swift \
  --out-dir "$out"

if [[ -f "$out/lockboxFFI.modulemap" ]]; then
  mv "$out/lockboxFFI.modulemap" "$out/module.modulemap"
fi

cp "$root/target/release/liblockbox_ffi.dylib" "$out/liblockbox_ffi.dylib"
install_name_tool -id "@rpath/liblockbox_ffi.dylib" "$out/liblockbox_ffi.dylib"

echo "Generated Swift bindings in $out"
ls -l "$out"
