# Ghost Cable

<img src="artwork/02-dead-air.png" width="112" height="112" alt="Dead Air, a cartoon ghost at a vintage broadcast microphone">

Ghost Cable records Mac playback through Core Audio. It captures stereo audio at the source sample rate in a 32-bit floating-point take. When you save, you can keep the original quality as WAV or export an MP3.

## [Download Ghost Cable for Mac](https://github.com/Rynos-DOP/ghost-cable/releases/latest)

macOS 14.2 or later · Apple silicon and Intel · tester build 15

Download **GhostCable-15.zip** from Releases, unzip it and move Ghost Cable to Applications. This build is ad-hoc signed. Apple has not notarized it, so macOS may block first launch. No GitHub account is needed. Use **Ghost Cable → Check for Updates…** to download and install signed releases. Automatic checks can be disabled in the same menu. Finish your recording before updating.

### Privacy

Recording, speech recognition and speaker detection run locally. Update checks contact Cloudflare and downloads use GitHub. **Anonymous activity…** is optional. With consent, the app sends a random ID when used, normally at most daily. Cloudflare receives the connection IP. The counter stores a hash of the ID with a rolling 30-day expiration. It collects no recordings, transcripts, names, email addresses, MAC addresses or IP addresses in the counter. Decline or disable it in the app menu to stop future check-ins. Existing entries expire automatically.

[Report a problem](https://github.com/Rynos-DOP/ghost-cable/issues) without attaching private audio or transcripts. [Release and activity instructions](distribution/README.md).

## Recording and transcription

Choose **Transcribe** on the left for **Ask me** (default), automatic transcription after saving, or **Off**. The bundled multilingual Whisper Small model runs locally. Settings also accepts a compatible whisper.cpp GGML model file. Keep a custom model in place while using it.

The **Library** keeps the full original audio, the selected trim range and the editable transcript under `~/Library/Application Support/Ghost Cable/Takes/Library`. Each save creates a library entry. An export can finish while you record a new take. If a destination fails, select the entry to export again. **Move to Trash** removes the library entry and its transcript. Exported files live separately.

Use **Import audio** for earlier WAV and MP3 recordings. Select a row to play, star or transcribe it. Click any passage to seek and play. Pause and resume with the round player button. Edit text in place, change the speaker beside a timestamp, or rename a speaker on the left. Copy the text or export TXT, Markdown or SRT. Speaker labels distinguish the app and microphone inputs. In Transcription settings, Callers defaults to automatic detection on the source alone. Choose a known count for better grouping. The microphone stays labelled Me. Choose 2–8 callers on the transcript sidebar and press Re-detect speakers to replace source labels without changing text, timestamps, microphone passages or global settings. Undo detection restores the previous assignments and names. For mixed audio, choose the expected count in **Transcription settings → Mixed audio** (2 by default, 2–8 supported, or skip). New mixed transcripts use this setting automatically. For an older mixed transcript, use **Detect speakers** to label the current text without retranscribing it. The local detector assigns each passage to the voice with the most overlap. Audio means no confident time overlap was found. Speaker numbers are specific to each recording. Check brief responses and overlapping speech before exporting.

The progress bar shows the current step and an approximate time remaining once enough progress has been reported. The estimate adjusts as processing speeds change.

On new recordings with a microphone, Ghost Cable stores the stereo playback alongside the mixed master. Rust reconstructs the time-aligned voice from those samples. When a microphone is selected, Save and **Mix & export audio** default to split stereo (source left, mic right). Mixed combines both for listening. Multitrack creates a new “Name - Tracks” folder containing two aligned files in your chosen format, preserving the original stereo source and centring the mic. Use WAV for editing. The Library faders adjust each gain. The extra track roughly doubles recording storage. Transcription uses the selected time range and processes each source separately.

The headphone ghost reacts to the recording level, plays with a jack, types, browses records and reads. Click the display for a wave. macOS Reduce Motion limits movement.

## Record Mac audio

1. Open **Ghost Cable.app** on a Mac running macOS 14.2 or later. The lower-left corner shows the installed version and build.
2. Click **Source** in the left column. Choose your browser to record its playback, or **Mac output** to capture playback across apps. For a meeting, select the calling app (or browser), choose your USB mic under **Microphone**, and use headphones. Open **Format** and choose **MP3**. Click **REC** and allow system audio and microphone access if macOS asks. By default, the exported stereo file has playback on the left and your microphone on the right. Set **Microphone** to **Off** to capture only playback. Mac playback and the microphone use independent capture paths. Ghost Cable mixes a mono microphone signal into both stereo playback channels, including when a Bluetooth headset uses a different sample rate.
3. Click **Pause** to suspend the take. Click **REC** again to append audio at the pause point. The timer on REC starts over for each section. **Total recorded** adds the sections together and excludes pauses.
4. Click the square **Stop** button to end the take. Choose a filename, folder, and format. To cut the beginning or end, use **Preview & trim**, drag the blue **IN** and **OUT** handles on the waveform, and audition the selection before saving.

The **Format** control in the left column sets the export default. You can also choose the format when saving. WAV preserves the captured samples. MP3 offers 192, 256, or 320 kbps. The native recorder works locally and doesn't need a loopback driver.

To catch the start of a song, open **Source** and turn on **Arm five-second pre-roll** before it starts. When you click **REC**, the take includes up to five seconds of audio from that source before the click.

Canceling the save window keeps the take available for trimming or exporting again. Ghost Cable also checks for an unfinished take when you reopen it. A take can hold about 3 hours and 6 minutes at 48 kHz stereo before reaching the WAV file size limit.

If the meters stay flat while audio is playing, check the selected source and Ghost Cable's system audio recording access in **System Settings → Privacy & Security**.

## Build and test

With Xcode Command Line Tools, a current macOS SDK, and Rust with the aarch64-apple-darwin and x86_64-apple-darwin targets installed, run these commands from the project folder.

```sh
./distribution/setup.sh
./build.sh
bash tests/test.sh
```

The [build script](build.sh) compiles the [Rust and Objective-C source](src/) for Apple silicon and Intel, packages the interface and native LAME encoder and whisper.cpp helper from vendor/, generates the app icon, and signs **Ghost Cable.app** locally. The [audio tests](tests/) exercise the recorder using generated stereo samples, including pause and resume, pre-roll, waveform and meter readings, and recovery of an interrupted WAV. They also compare trimmed WAV samples with the original and decode MP3 exports at all three bitrates. Run the tests in a normal Mac terminal so they can access the system audio decoder.

### Build 11 transcription

Select the expected speaker count and choose **Re-transcribe as copy** to keep the original intact. Fresh transcripts use multilingual Small with word timing, split at speaker changes before grouping words into passages. Re-detect speakers keeps existing passage boundaries and edits. Custom models and CPU retries use standard token offsets. The helper compares short speech windows with longer turns from the same recording. Reference vectors stay in memory and are discarded when the job ends. Short or overlapping words may still be missed. The microphone is always processed separately on dual recordings.

## Build 12 · Conversation

Open a transcript to group consecutive passages from one speaker. A three-second pause or a long turn starts another paragraph. Click a phrase to play its original audio. Choose **Timed · Edit** to correct the source text or speaker labels. Text, Markdown and Copy use the current view. SRT always uses the original timed cues.

English punctuation runs locally on demand with Edge-Punct-Casing through Sherpa ONNX. The reading view is temporary. Predictions can misplace pauses or questions, especially during interruptions. The model never replaces the stored transcript. Other languages still get paragraph grouping.

## Build 13 · Meetings and speaker review

Select **New take** after finishing the previous recording. **Meeting** uses the selected microphone alone at 48 kHz. No app source or system output tap is needed. Select automatic detection or one to eight speakers. The meeting auto-transcribe checkbox is separate from Recorder’s on-save policy. The recording uses the standard two-channel float recovery format with identical channels, no separate playback track, and exports a mono WAV. MP3 retains the existing stereo encoder.

The estimate under Format refreshes about every three seconds. It uses the smaller of the per-file 4 GiB WAV limit and free disk space after allowing for library and export staging plus a 1 GiB reserve. The ready-state rate is provisional until the device opens. Available space can change. Estimates assume the same destination disk.

**Settings → Engine** selects Whisper, Parakeet v3 or Qwen3-ASR 1.7B. Changing engines from Meeting or Detection & engines also selects automatic language detection. Use Parakeet for English and Qwen for mixed Mandarin and English. Language switching and word alignment can make errors. Use **Re-transcribe as copy** to compare engines. The chosen engine applies to future transcriptions across modes.

Meeting transcripts open in **All passages**. Preview a representative clip beside a name, rename speakers, edit text and change labels. **Needs review** highlights short voices, weak timing matches and overlapping clusters. These flags are heuristics and can miss mistakes. Confirm the label or choose another. Use **Video playback** manually for media, then tick **Exclude video playback from export**. Copy, text, Markdown and subtitles respect that exclusion. Conversation view groups consecutive turns.

### Local runtime on this Mac

Whisper Small and the speaker detector ship inside the app. Optional engines use the local Apple Silicon installation in ~/Library/Application Support/Ghost Cable/Engines13. Copying the app alone to a different Mac does not install these engines. The Python 3.12 virtual environment qenv uses the local uv interpreter and mlx-audio 0.6.12. The qmodel and qalign directories contain mlx-community/Qwen3-ASR-1.7B-bf16 and mlx-community/Qwen3-ForcedAligner-0.6B-bf16. The fluidaudiocli executable uses FluidAudio e2097ea with its transcribe and process commands. Parakeet relies on the existing FluidAudio/Models/parakeet-tdt-0.6b-v3 cache under Application Support. Keep these runtimes and caches in place. Engine selection checks local availability. The signed application runs resources/speech.py against private scratch audio. Building the app does not fetch models.

## Build 14 · Meeting audio and live captions

* Choose **Solo · 1 speaker** for one person. In Speaker review, **Combine as one speaker** corrects an existing single-track transcript. Undo detection restores the previous labels. Video passages stay separate.
* **Mic gain** applies digital gain from −12 to +18 dB to the recorded room mic. Auto adjusts it during speech and limits peaks. Start at 0 dB. Music and room noise can also get louder. Use headphones when playing audio.
* **Live captions** uses locally installed Parakeet v3 to preview the last eight seconds every few seconds. The text can change. Transcribe after saving creates the full transcript with your selected engine and speaker settings.
* **Playback** changes only listening volume in the library, review and trim views. Reset returns to 0 dB. The setting is remembered and never affects exported audio.
