# SmartGrade phone feasibility • December 14, 2026

**Decision.** Keep written grading remote. The new pilot weights fit comfortably on a phone, but they solve narrow subtasks. No production app behavior changed. They cannot transcribe a paragraph, grade arbitrary questions or replace the remote model. There were no approved SmartGrade training examples, no local CUDA device, no connected Android phone and insufficient local storage to run the full multimodal model.

## Measurements

| Model | Training | Independent check | Result |
|---|---:|---:|---:|
| EMNIST Balanced isolated glyphs | 112,800 | 18,800 test images | 15,651 correct (83.25%) |
| ASAP-SAS item 1 | 1,174 | 154 validation texts | 94 exact |
| ASAP-SAS item 2 | 894 | 137 validation texts | 74 exact |
| ASAP-SAS item 5 | 1,251 | 176 validation texts | 143 exact |
| ASAP-SAS item 6 | 1,217 | 205 validation texts | 180 exact |
| ASAP-SAS item 10 | 1,150 | 168 validation texts | 120 exact |

The five scorers matched Score1 on 611 of 840 short answers (72.74%). Mean absolute error was 0.287 raw marks across items with different maxima. Exact duplicate texts after case and whitespace normalization were excluded across training and validation within each prompt. No claim is made about separation by student. The models learn hashed word and word-pair patterns for their specific prompt and cannot check a new rubric. Validation used supplied text, so transcription errors are excluded. This does not measure the required 98% whole-exam agreement within three percentage points.

The 47-class character model uses one hidden layer. Some letter classes merge upper and lower case. It expects one centered, upright 28 × 28 grayscale character, with white ink on black. It has no word segmentation, mathematical layout recognition or punctuation support.

The six quantized files total 127,640 bytes. Android SDK 36.0.0 D8 produced 4,036 bytes of DEX bytecode at minimum API 24. Desktop Java replay matched all six Python correct counts. Timing on an Intel Xeon desktop JVM averaged 19.84 microseconds per glyph and roughly 42–79 microseconds per short answer, excluding camera, image preparation and model loading. These are not measurements of Android performance.

## Device planning estimates

- **Current app with remote AI or a small pilot.** Use a 64-bit ARM phone with Android 7.0 (API 24) or newer, 4 GB RAM and 1 GB free plus space for scans. API 24 is the installed Flutter SDK minimum. The other values are suggested starting hardware, not tested minimums. Use a currently supported Android release for student records.
- **Experimental local vision model.** Start testing on a recent ARM64 phone with 8 GB RAM and 6 GB free, preferably 12 GB RAM for larger images or long responses. One [community quantization](https://huggingface.co/dekthedev/Qwen2.5-VL-3B-Instruct-GGUF) lists 1.93 GB for Q4_K_M and 1.34 GB for the image projector. Android, working buffers, image tokens and generation cache also need RAM. The [original weights](https://huggingface.co/Qwen/Qwen2.5-VL-3B-Instruct/tree/main) are about 7.52 GB. A Colab adapter still requires compatible base weights, conversion and a mobile vision runtime.
- **Device acceptance.** Test the exact deployment build on physical phones. Measure peak memory, latency, failures, battery and sustained temperature over a class set. Compare the same scanned answers before and after quantization. No phone minimum or full-model accuracy has been established experimentally.

## Reproduce

Run from the repository root with Python 3.11 and NumPy. Both scripts fetch pinned public data into memory. For the replay, place a JDK on PATH, set JAVA_HOME and ANDROID_HOME and install Android build tools 36.0.0 (or set BUILD_TOOLS to the installed version).

```sh
python training/train_portable.py
python training/check_portable.py
```

[Training code](train_portable.py) writes [weights and metrics](portable/). [Java inference](PortableModels.java) accepts InputStreams for the binary files. The check compiles DEX and replays labels using desktop Java. It does not install an APK. The production Android app does not load these experimental files.

Sources: [EMNIST Balanced mirror](https://huggingface.co/datasets/Heliosoph/EMNIST), [EMNIST class mapping](https://docs.pytorch.org/vision/main/_modules/torchvision/datasets/mnist.html), [ASAP-SAS S-GRADES splits](https://huggingface.co/datasets/nlpatunt/D_ASAP-SAS). Check dataset and model terms before redistribution. No student samples are included in these outputs.
