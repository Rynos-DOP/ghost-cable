#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
./rust-build.sh "$base"
app="$base/Test.app"
ditto 'Ghost Cable.app' "$app"
plutil -replace CFBundleIdentifier -string local.ghost2.bridge-test "$app/Contents/Info.plist"
clang -fobjc-arc -O2 -F"$app/Contents/Frameworks" -framework Sparkle tests/integration.m src/GCCapture.m src/GCMicrophone.m src/Library.m src/Export.m "$base/libghost.a" "$app/Contents/Frameworks/libmp3lame.0.dylib" -Wl,-rpath,@executable_path/../Frameworks -L"$app/Contents/Frameworks" -lsherpa-onnx-c-api -framework NaturalLanguage -framework Security -framework SystemConfiguration -framework Cocoa -framework CoreAudio -framework CoreMedia -framework AVFAudio -framework AVFoundation -framework WebKit -framework AudioToolbox -framework UniformTypeIdentifiers -o "$app/Contents/MacOS/GhostCable"
codesign --force --sign - "$app"
export GHOST_CABLE_TEST_STORE=$(mktemp -d "$base/check.XXXX")
say -v Samantha -o "$base/a.aiff" "Welcome to the morning meeting. We need a new recording of our test session. Can you please tell me how the project is going today?"
say -v Daniel -o "$base/b.aiff" "The project is nearly complete. Our team has finished the first round of interviews. We are planning another round of tests tomorrow."
export QA_INPUT="$base/input.wav"
ffmpeg -loglevel error -i "$base/a.aiff" -i "$base/b.aiff" -filter_complex '[0:a][1:a]concat=n=2:v=0:a=1,aloop=loop=4:size=2147483647' -t 48 -ac 2 -ar 48000 -c:a pcm_f32le "$QA_INPUT"
"$app/Contents/MacOS/GhostCable"
