#!/bin/bash
set -eu
# Pass a FluidAudio checkout built at e2097ea in release mode.
src=$(cd "$1" && pwd)
out="$2"
test "$(git -C "$src" rev-parse HEAD)" = e2097ea7cca9e1457c927d16e3aea97053f0e3b0
b="$src/.build/release"
nemo="$src/.build/artifacts/fluidaudio/NemoTextProcessing/NemoTextProcessing.xcframework/macos-arm64_x86_64"
swiftc -parse-as-library -O -target arm64-apple-macosx14.2 -I "$b/Modules" -I "$src/Sources/FastClusterWrapper/include" -I "$src/Sources/MachTaskSelfWrapper/include" -I "$nemo/Headers" src/Captions.swift "$b/FluidAudio.build/"*.o "$b/FastClusterWrapper.build/"*.o "$b/MachTaskSelfWrapper.build/"*.o "$nemo/libtext_processing_rs.a" -lc++ -o "$out"
