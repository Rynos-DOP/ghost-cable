#!/bin/sh
set -eu
project=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
for arch in aarch64 x86_64; do
    MACOSX_DEPLOYMENT_TARGET=14.2 rustc --edition=2021 --target "$arch-apple-darwin" --crate-type staticlib -C panic=abort -O "$project/src/audio.rs" -o "$1/$arch.a"
done
lipo -create "$1/aarch64.a" "$1/x86_64.a" -output "$1/libghost.a"
