#!/usr/bin/env sh
set -eu

# Use the embedded variant of the installed Swift 6.4.3 WASM SDK.
sdk_root="$HOME/.swiftpm/swift-sdks/swift-6.4.3-RELEASE_wasm.artifactbundle/swift-6.4.3-RELEASE_wasm/wasm32-unknown-wasip1"
test -d "$sdk_root/WASI.sdk" || { echo "Swift SDK swift-6.4.3-RELEASE_wasm is missing" >&2; exit 1; }
resource_dir="$sdk_root/swift.xctoolchain/usr/lib/swift"
build_dir=.build/wasm
mkdir -p "$build_dir/module-cache"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$build_dir/module-cache}"

swiftc -target wasm32-unknown-wasip1 -sdk "$sdk_root/WASI.sdk" \
  -resource-dir "$resource_dir" -enable-experimental-feature Embedded -wmo -O \
  -c Sources/main.swift -o "$build_dir/image.o"
wasm-ld --no-entry --export-memory --initial-memory=5242880 \
  --strip-all --compress-relocations \
  --export=camera_step --export=image_width --export=image_height --export=image_pixels \
  "$build_dir/image.o" -L"$sdk_root/WASI.sdk/lib/wasm32-wasip1" -lm -lc -o image.wasm
echo "Built image.wasm"
