# What ships with Ghost Cable

The libraries, models and tools below keep their own licenses. The links point to the license texts and notices we distribute. In the Mac app, choose **Show Package Contents** in Finder and open **Contents → Resources** to read them.

| Component | What it does | Terms |
| --- | --- | --- |
| [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and [Whisper Small](https://github.com/openai/whisper) | Local transcription | MIT for the [engine](vendor/Whisper-LICENSE.txt) and [model](vendor/Whisper-model-LICENSE.txt) |
| [LAME 3.100](https://lame.sourceforge.io/) | MP3 encoding | [GNU Library General Public License](vendor/LAME-COPYING.txt) |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) and [ONNX Runtime](https://github.com/microsoft/onnxruntime) | Run speech models | [Apache 2.0](vendor/Sherpa-License.txt), [MIT](vendor/ORT-License.txt) and [additional notices](vendor/ORT-Notices.txt) |
| [pyannote segmentation](https://huggingface.co/pyannote/segmentation-3.0) and [3D-Speaker](https://github.com/modelscope/3D-Speaker) | Estimate when speakers change | [MIT](vendor/Segmentation-License.txt) and [Apache 2.0](vendor/3DSpeaker-License.txt) |
| [Edge-Punct-Casing](https://huggingface.co/frankyoujian/Edge-Punct-Casing) | English punctuation | [Apache 2.0](vendor/Sherpa-License.txt) |
| [Sparkle](https://sparkle-project.org/) | Mac updates | [Sparkle and bundled component notices](vendor/Sparkle-LICENSE.txt) |

[Build details and model sources](vendor/Notices.txt) describe the converted models and the LAME build. The app includes the LAME source archive. To use a compatible modified library, replace libmp3lame.0.dylib in vendor and rebuild Ghost Cable. Keep the notices and corresponding source with any redistributed binaries.

The optional Build 17 caption helper links [FluidAudio](https://github.com/FluidInference/FluidAudio) and its dependencies. See the [license and notices](vendor/FluidAudio-LICENSE.txt). Parakeet models, the FluidAudio CLI and Qwen remain separate local installations.

Build 19 uses [whisper.cpp 1.9.6](https://github.com/ggml-org/whisper.cpp/releases/tag/v1.9.6) and optionally [FluidAudio 0.18.8](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.8). The local test installation uses [Whisper Large v3 Turbo Q5](https://huggingface.co/ggerganov/whisper.cpp), [Nemotron Unified](https://huggingface.co/FluidInference/nemotron-labs-unified-asr-0.6b-coreml) and [Sortformer](https://huggingface.co/FluidInference/diar-streaming-sortformer-coreml). These model downloads are separate from the application. Check the respective model cards and terms before redistributing them.
