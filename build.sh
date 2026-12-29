#!/bin/sh
set -eu

project=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
art="$project/artwork/02-dead-air.png"
target="$project/Ghost Cable.app"
stage=$(mktemp -d "$project/.ghost-cable-build.XXXXXX")
bundle="$stage/Ghost Cable.app"
iconset="$stage/GhostCable.iconset"

cleanup() {
    if [ -d "$stage/previous.app" ] && [ ! -e "$target" ]; then
        mv "$stage/previous.app" "$target" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$iconset"
cp "$project/src/Info.plist" "$bundle/Contents/Info.plist"
cp "$project/resources/speech.py" "$bundle/Contents/Resources/"
mkdir -p "$bundle/Contents/Resources/ui"
cp "$project/resources/ui/"*.css "$project/resources/ui/"*.html "$project/resources/ui/"*.js "$project/resources/ui/GhostDots.ttf" "$bundle/Contents/Resources/ui/"
frameworks="$bundle/Contents/Frameworks"
mkdir -p "$frameworks"
ditto "$project/.deps/Sparkle.framework" "$frameworks/Sparkle.framework"
cp "$project/LICENSE" "$project/BRANDING.md" "$bundle/Contents/Resources/"
"$project/rust-build.sh" "$stage"
cp "$project/vendor/"*.onnx "$bundle/Contents/Resources/"
for lib in libonnxruntime.1.17.1.dylib libsherpa-onnx-c-api.dylib; do
    cp "$project/vendor/$lib" "$frameworks/"
    codesign --force --sign - "$frameworks/$lib"
done
xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.2 -O2 "$project/src/voices.c" -L"$frameworks" -lsherpa-onnx-c-api -Wl,-rpath,@executable_path/../Frameworks -o "$bundle/Contents/MacOS/voices"
codesign --force --sign - "$bundle/Contents/MacOS/voices"
cp "$project/vendor/libmp3lame.0.dylib" "$frameworks/"
if [ -x "$project/.deps/gc-captions" ]; then
    cp "$project/.deps/gc-captions" "$bundle/Contents/MacOS/"
    codesign --force --sign - "$bundle/Contents/MacOS/gc-captions"
fi
cli="${GC_WHISPER_CLI:-$project/vendor/whisper-cli-1.9.6}"
if [ -z "${GC_WHISPER_CLI:-}" ] && [ ! -x "$cli" ]; then
    echo "Using the existing vendor Whisper helper. Install whisper-cli-1.9.6 to upgrade." >&2
    cli="$project/vendor/whisper-cli"
fi
cp "$cli" "$bundle/Contents/MacOS/whisper-cli"
cp "$project/vendor/"*.txt "$project/vendor/"*.bin "$project/vendor/"*.tar.gz "$bundle/Contents/Resources/"
if [ "$(basename "$cli")" = whisper-cli-1.9.6 ]; then
    sed -i '' 's/whisper.cpp v1.8.3/whisper.cpp v1.9.6/' "$bundle/Contents/Resources/Notices.txt"
fi
codesign --force --sign - "$frameworks/libmp3lame.0.dylib"
codesign --force --sign - "$bundle/Contents/MacOS/whisper-cli"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"

# Compile the macOS icon slots from the selected full-resolution artwork.
for size in 16 32 128 256 512; do
    /usr/bin/sips -z "$size" "$size" "$art" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((2 * size))
    /usr/bin/sips -z "$retina" "$retina" "$art" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$iconset" -o "$bundle/Contents/Resources/GhostCable.icns"

/usr/bin/xcrun --sdk macosx clang -arch arm64 -arch x86_64 -mmacosx-version-min=14.2 \
    -fobjc-arc -O2 "$project/src/main.m" "$project/src/Library.m" "$project/src/GCCapture.m" "$project/src/GCMicrophone.m" "$project/src/Export.m" \
    -F"$frameworks" -framework Sparkle -framework NaturalLanguage -L"$frameworks" -lsherpa-onnx-c-api -framework Cocoa -framework CoreAudio -framework CoreMedia -framework AVFAudio -framework AVFoundation -framework WebKit "$stage/libghost.a" "$frameworks/libmp3lame.0.dylib" -Wl,-rpath,@executable_path/../Frameworks -framework Security -framework SystemConfiguration \
    -framework AudioToolbox -framework UniformTypeIdentifiers -o "$bundle/Contents/MacOS/GhostCable"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"

if [ -d "$target" ]; then
    mv "$target" "$stage/previous.app"
fi
mv "$bundle" "$target"
printf 'Built %s\n' "$target"
