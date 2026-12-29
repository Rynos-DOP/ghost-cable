#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .deps
if ! test -d .deps/Sparkle.framework; then
 (cd .deps
 curl -fLsS --retry 3 https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz -o sparkle.tar.xz
 echo '34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  sparkle.tar.xz' | shasum -a 256 -c -
 tar xf sparkle.tar.xz)
fi
if ! test -f vendor/ggml-small.bin; then
 (cd .deps
 curl -fLsS --retry 3 https://github.com/Rynos-DOP/ghost-cable/releases/download/deps-v1/GhostCable-vendor.tar -o GhostCable-vendor.tar
 shasum -a 256 -c ../distribution/vendor.sha256
 tar xf GhostCable-vendor.tar -C ..)
fi

# The original vendor archive supplies the older Whisper helper.
if ! test -x vendor/whisper-cli-1.9.6; then
 (cd .deps
 archive=WhisperCLI-1.9.6-macOS.tar
 curl -fLsS --retry 3 "https://github.com/Rynos-DOP/ghost-cable/releases/download/build-19/$archive" -o "$archive"
 echo "af398909c1eb46cce80df9467d4fdd17602dfe2e5d02a684c690b702f72cfa13  $archive" | shasum -a 256 -c -
 tar xf "$archive" -C .. vendor/whisper-cli-1.9.6)
fi
