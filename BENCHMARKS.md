# Ghost Cable 2.1, Build 16 compared with Build 15

On an Apple M3 Pro running macOS 26.6.2, WAV export finished about 27% sooner. MP3 export was within 2% of Build 15. The recording path took longer to process the same input at maximum speed. We have no evidence of an overall speed or stability improvement.

## Two minutes of generated audio

Each build ran once to warm up, then ten more times in separate processes. We alternated which build went first. The table shows medians. Times are in milliseconds. Memory is the process high-water mark through each phase, in MiB. It includes the test harness and excludes the app window, speech models and separate processes.

| Phase | 15 elapsed | 16 elapsed | 15 CPU | 16 CPU | 15 peak | 16 peak |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Capture | 262.36 | 276.01 | 243.44 | 232.81 | 8.75 | 8.79 |
| WAV export | 35.72 | 26.13 | 31.68 | 20.31 | 9.30 | 9.48 |
| MP3 export, 256 kbps | 468.72 | 460.07 | 466.45 | 457.18 | 9.92 | 10.08 |

The last pair of runs produced identical SHA-256 hashes for the original recording, WAV export and MP3 export. The WAV transfer block increased from 4,096 to 16,384 frames, so the timing difference cannot be attributed to Rust alone.

## Two hours of packets

Each version processed 720,000 ten-millisecond packets at 48 kHz with automatic gain, 72 pause and resume cycles and regular WAV header checkpoints. Both wrote 345,600,000 stereo frames and the same 2,764,800,044-byte file. SHA-256 was 25abc527634df4087aa5f3596f60e6d2f6273e249003bbc8919b65aa2c10bb45.

| Build | Elapsed seconds | CPU seconds | Peak MiB |
| --- | ---: | ---: | ---: |
| 15 | 18.41 | 14.02 | 8.77 |
| 16 | 20.80 | 17.86 | 8.80 |

This was one accelerated run per build. The timer includes generating the signal and writing to disk. It excludes hashing. The test replaces the microphone device and runs the real meeting packet handler as fast as possible. A two-hour live meeting, Bluetooth changes, battery use and sleep recovery still need field testing. No speech recognition speed or accuracy comparison was made.

## Reproduce the comparison

Install the build prerequisites in the README and Python 3.11 or later. Run the following from a clean checkout with the build-15 tag. Allow 5 GB of temporary disk space after setup.

```sh
./distribution/setup.sh
scratch=$(mktemp -d)
mkdir "$scratch/base"
git archive build-15 | tar xf - -C "$scratch/base"
cp vendor/libmp3lame.0.dylib "$scratch/base/vendor/"
tests/benchmark.sh "$scratch/base" "$scratch/15"
tests/benchmark.sh . "$scratch/16"
python3 tests/compare.py "$scratch/15/bench" "$scratch/16/bench"
python3 tests/long.py "$scratch/15/bench"
python3 tests/long.py "$scratch/16/bench"
```

Run tests/integration.sh after building the app for a separate UI test with macOS speech synthesis, Whisper, speaker detection, review, undo and library reload. It needs ffmpeg and the Samantha and Daniel system voices. It uses an isolated library and runs without update checks or activity reporting.
