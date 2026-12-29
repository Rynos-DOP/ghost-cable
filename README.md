# Ghost Cable

<img src="artwork/02-dead-air.png" width="112" height="112" alt="Dead Air, a cartoon ghost at a vintage broadcast microphone">

Ghost Cable records the sound from a Mac app, a microphone or both. Use it to capture a call, record a meeting around a table or turn an existing audio file into a searchable transcript. Your audio stays on your Mac.

## [Download Ghost Cable for Mac](https://github.com/Rynos-DOP/ghost-cable/releases/latest)

You'll need macOS 14.2 or later on an Apple silicon or Intel Mac. Open the release, download the GhostCable ZIP under **Assets**, unzip it and drag Ghost Cable into Applications. You don't need a GitHub account.

This is a test build. Apple hasn't notarized it, so macOS may block the first launch. From Build 15 onwards, choose **Ghost Cable → Check for Updates…** to install signed updates. You can turn off automatic checks in the same menu.

## Screenshots

Here's Build 17 with sample recordings and dialogue. Click any image for a closer look. The Meeting screenshot shows live captions with the optional Parakeet setup.

| Recorder | Meeting |
| --- | --- |
| [![Stereo recording with peak meters](screenshots/recorder.png)](screenshots/recorder.png) | [![Room microphone and live captions](screenshots/meeting.png)](screenshots/meeting.png) |
| **Recording library** | **Speaker review** |
| [![Search and play recordings](screenshots/library.png)](screenshots/library.png) | [![Check speaker assignments while listening](screenshots/review.png)](screenshots/review.png) |

## Make your first recording

Before you start, make sure you have permission to record and share the audio.

1. For a call, open **Recorder**, choose the calling app as your source and select your mic. Headphones help keep the other person's voice out of your mic. For a room recording, open **Meeting** and choose one microphone.
2. Click **REC** and check the meters. If you're the only one speaking in Meeting mode, choose **Solo · 1 speaker**.
3. Click **Stop** to name the file and save it as WAV or MP3. You can trim the ends before saving.
4. Open **Library** to transcribe the recording. Click a passage to hear it again. Check the speaker names and wording before sharing a transcript.

Whisper Small comes with the app. Live captions need a separate local Parakeet installation. The [user guide](GUIDE.md) covers microphone gain, speaker review, export options and optional engines.

### Privacy

Recording, speech recognition and speaker detection run locally. Update checks contact Cloudflare and downloads use GitHub. **Anonymous activity…** is optional. With consent, the app sends a random ID when used, normally at most daily. Cloudflare receives the connection IP. The counter stores a hash of the ID with a rolling 30-day expiration. It collects no recordings, transcripts, names, email addresses, MAC addresses or IP addresses in the counter. Decline or disable it in the app menu to stop future check-ins. Existing entries expire automatically.

[Report a problem](https://github.com/Rynos-DOP/ghost-cable/issues) without attaching private audio or transcripts. [Release and activity instructions](distribution/README.md).

## What’s new in Build 19

With two wireless microphones, select **Meeting → Stereo L/R** and set the receiver to stereo. Check the two meters before recording. Ghost Cable keeps both channels in your WAV and reduces mic bleed when transcribing. Speaker review flags likely overlaps and lets you name each mic.

Whisper Small and standard speaker detection are included. Additional engines require separate local setup. See the [user guide](GUIDE.md) for details.

## How it works

In Ghost Cable 2.1, Rust handles [recording and recovery](src/capture.rs), [audio remixing](src/audio.rs), [export and speech job stages](src/pipeline.rs) and [library file storage](src/catalog.rs). The [benchmark results](BENCHMARKS.md) compare it with Build 15.

Objective-C connects to Core Audio and handles device access, the recording controls, playback and library views. The interface runs in WebKit. Ghost Cable uses native LAME for MP3, whisper.cpp for transcription and Sherpa ONNX for speaker detection. The [Rust build script](rust-build.sh) builds for Apple silicon and Intel.

## Build and test

With Xcode Command Line Tools, a current macOS SDK, and Rust with the aarch64-apple-darwin and x86_64-apple-darwin targets installed, run these commands from the project folder.

```sh
./distribution/setup.sh
./build.sh
bash tests/test.sh
```

The [build script](build.sh) compiles the [Rust and Objective-C source](src/) for Apple silicon and Intel, packages the interface and native LAME encoder and whisper.cpp helper from vendor/, generates the app icon, and signs **Ghost Cable.app** locally. The [audio tests](tests/) exercise the recorder using generated stereo samples, including pause and resume, pre-roll, waveform and meter readings, and recovery of an interrupted WAV. They also compare trimmed WAV samples with the original and decode MP3 exports at all three bitrates. Run the tests in a normal Mac terminal so they can access the system audio decoder.

## Third-party software

See [libraries, models and licenses](THIRD_PARTY.md) for credits and redistribution terms.

## License

Ghost Cable's original code and documentation use the [MIT license](LICENSE). The [name, icon and ghost artwork](BRANDING.md) are separate. If you distribute a fork, give it your own name and artwork.

### Optional persistent caption helper

The release build can include a native Apple silicon helper. Build [FluidAudio](https://github.com/FluidInference/FluidAudio) at commit e2097ea7cca9e1457c927d16e3aea97053f0e3b0 with the command below inside its checkout. Then run the helper script from Ghost Cable after distribution/setup.sh and before build.sh.

    swift build -c release --disable-default-traits --traits Diarizer

    ./distribution/captions.sh /path/to/FluidAudio .deps/gc-captions
    ./build.sh

The helper uses an existing local Parakeet v3 model and does not download speech models. Without the helper, an existing FluidAudio CLI installation can still provide rolling previews. To test the resident helper with synthetic speech, run GC_TEST_LIVE=1 tests/integration.sh on a configured Mac.
