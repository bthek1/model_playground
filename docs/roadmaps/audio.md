# Audio Models in the Browser (WebGPU or CPU)

> The record for the **Audio** category of `components/layout/taskTaxonomy.ts`: which checkpoint each
> task uses, what was measured, and where the code lives. Sections 1 and 2 describe plumbing the other
> categories build on. The rules to follow when you edit the code are in
> [`modules/audio.md`](../modules/audio.md).

**The category is complete at five of six.** Text to Audio shipped and was then cut for size.

| Taxonomy task | Route | Status |
|---|---|---|
| Text to Speech | [`/text-to-speech`](../../frontend/src/routes/text-to-speech.tsx) | Shipped: Kokoro, MMS-VITS, SpeechT5 |
| Text to Audio | none | **Cut**: MusicGen is 599 MB WASM / 1127 MB WebGPU, and the only browser music model there is |
| Automatic Speech Recognition | [`/asr`](../../frontend/src/routes/asr.tsx) | Shipped: Whisper, Moonshine, live mic |
| Audio to Audio | [`/audio-to-audio`](../../frontend/src/routes/audio-to-audio.tsx) | Shipped: DeepFilterNet3 on bare ONNX |
| Audio Classification | [`/audio-classification`](../../frontend/src/routes/audio-classification.tsx) | Shipped: AST, wav2vec2-KS, CLAP |
| Voice Activity Detection | [`/vad`](../../frontend/src/routes/vad.tsx) | Shipped: Silero VAD v5 on bare ONNX, plus an energy baseline ([#9](https://github.com/bthek1/model_playground/issues/9)) |

`just fe-e2e-models` checks every model id below against the Hub. Run it before you add one.

---

## The feasibility bar this file is filtered by

The two tests, and how to measure for them, are in
[`modules/audio.md`](../modules/audio.md#the-feasibility-bar). Text to Audio fails the size test (§3.4).

`/vad` is this category's one CPU-only route, on purpose (§3.6). `/audio-to-audio` probes WebGPU first
and falls back, because DeepFilterNet3's graph is convolutional. Each page says which backend it used.

---

## 1. The runtime, and how a backend is chosen

| Package | Runs |
|---|---|
| `@huggingface/transformers` | the Transformers.js pipelines, on ONNX Runtime Web |
| `kokoro-js` | Kokoro TTS |
| `onnxruntime-web` | bare ONNX: speech enhancement (§3.5) and VAD (§3.6) |

| Backend | Speed | Needs |
|---|---|---|
| WebGPU | 5–30x faster than CPU | a secure context (HTTPS or `localhost`), and `dom.webgpu.enabled` on Firefox |
| WASM (CPU) | slower | nothing. It is the fallback and must never break |

The probe and the precision table are in
[`model/backend.ts`](../../frontend/src/model/backend.ts). The size guardrail is in
[`model/size.ts`](../../frontend/src/model/size.ts).

```ts
import { pickBackend, loadOpts, asrLoadOpts } from "@/model/backend";

const backend = await pickBackend();  // "webgpu" | "wasm", never throws
const opts = loadOpts(backend);       // { device: "webgpu", dtype: "fp16" } | { device: "wasm", dtype: "q8" }
```

- `pickBackend()` requests an *adapter*, because some browsers expose `navigator.gpu` with no usable
  GPU behind it.
- The backend is resolved **once inside the worker, before `ready`**, and stays fixed for that
  worker's life (model-page-pattern §6).
- `asrLoadOpts()` is the exception for ASR: fp32 decoder on WASM. The reason is in
  [`modules/audio.md`](../modules/audio.md#backend-and-precision).
- Weights are held in Cache Storage, so a second load is free and works offline. `model/cache.ts`
  probes that bucket for the picker's `Cached` badge. A cache hit never starts a load.

---

## 2. Audio I/O — the browser's `soundfile` + `librosa`

[`audio/io.ts`](../../frontend/src/audio/io.ts) decodes and resamples with the Web Audio API.

```ts
import { decodeToMono, recordMic } from "@/audio/io";

const audio = await decodeToMono(await file.arrayBuffer());  // mono Float32 @ 16 kHz
const take  = await recordMic(5);                            // 5 s from the mic
```

- `decodeToMono` renders through an `OfflineAudioContext` created at the target rate, which resamples.
  It accepts any format the browser decodes: wav, mp3, ogg, flac.
- **16 kHz is the default.** Speech enhancement passes `SAMPLE_RATE` (48 kHz) instead (§3.5).
- **Routes use [`useAudioPick`](../../frontend/src/hooks/useAudioPick.ts)** with
  [`AudioSourcePanel`](../../frontend/src/components/audio/AudioSourcePanel.tsx), not these functions.
  It holds a decoded clip and runs nothing
  ([model-page-pattern.md §1.6](../standards/model-page-pattern.md)). Pass `sampleRate` to it.
- **`take()` returns a copy.** Every audio worker detaches the buffer it receives. Handing over the
  stored clip would blank the input waveform and leave the second GENERATE with nothing to send.
- `play` and `toWavBlob` handle playback and WAV export. `audio/waveform.ts` reduces a `Float32Array`
  to the min/max envelope the output panels draw.

### Everything runs in a Web Worker

The worker lifecycle, the pending table and the two state machines exist once, in
[`model/useModelWorker.ts`](../../frontend/src/model/useModelWorker.ts). A task hook is a thin typed
wrapper. Every engine owes three behaviours: one model live at a time (null the reference first, then
dispose), warm-up on load, and never blocking the main thread. The details are in
[`modules/audio.md`](../modules/audio.md#workers-and-engines).

| Worker | Owns |
|---|---|
| [`audio/pipeline.worker.ts`](../../frontend/src/audio/pipeline.worker.ts) | every discriminative pipeline task. The task string travels in the `load` message |
| [`audio/asr.worker.ts`](../../frontend/src/audio/asr.worker.ts) | ASR, because it drives the real-time capture loop |
| [`audio/tts.worker.ts`](../../frontend/src/audio/tts.worker.ts) | text to speech: Kokoro and MMS/SpeechT5 behind one `TtsSynthesizer` interface |
| [`audio/enhance/enhance.worker.ts`](../../frontend/src/audio/enhance/enhance.worker.ts) | bare ONNX Runtime with hand-written DSP |
| [`audio/vad/vad.worker.ts`](../../frontend/src/audio/vad/vad.worker.ts) | bare ONNX Runtime, recurrent frame loop, *and* the no-weights energy baseline |

---

## 3. Task by task

### 3.1 Automatic Speech Recognition — shipped

Catalogue [`audio/types.ts`](../../frontend/src/audio/types.ts) · hooks `useAsr`, `useLiveAsr`.
It runs faster than real time on a laptop GPU, and streams.

| Model | Params | Download | Notes |
|---|---|---|---|
| `onnx-community/whisper-base` | 74M | 140 MB WebGPU · **221 MB WASM** | timestamps, 99 languages, translate |
| `onnx-community/moonshine-tiny-ONNX` | 27M | 82 MB WASM | English, low latency, the live-caption choice |

- The WASM download is about 3x the params estimate because of the fp32 decoder, so both entries carry
  measured `bytes`.
- Live transcription re-transcribes only the last 30 s, and skips ticks with no new speech (§3.6).
- Qwen3-ASR and Parakeet have no ONNX export.

### 3.2 Audio Classification — shipped

Catalogue [`audio/classification.ts`](../../frontend/src/audio/classification.ts) · hook
`useAudioClassifier` over `usePipeline`.

| Model | Pipeline task | Notes |
|---|---|---|
| `Xenova/ast-finetuned-audioset-10-10-0.4593` | `audio-classification` | 527 AudioSet sound-event tags |
| `Xenova/wav2vec2-base-superb-ks` | `audio-classification` | speech-command keyword spotting |
| `Xenova/clap-htsat-unfused` | `zero-shot-audio-classification` | score against free-text prompts |

- **Use the `Xenova/*` repos.** `onnx-community/*` does not exist for AST or wav2vec2-KS: the Hub
  returns 401 and the load fails with "Unauthorized access to file".
- To add a discriminative audio task, extend the `PipelineTask` union in `audio/pipelineTypes.ts`. It
  does not need a new worker.

### 3.3 Text to Speech — shipped

Catalogue [`audio/tts.ts`](../../frontend/src/audio/tts.ts) · hook `useTts`.

| Model | Params | Path | Notes |
|---|---|---|---|
| `onnx-community/Kokoro-82M-v1.0-ONNX` | 82M | `kokoro-js` | the default. Best small-model quality, six named voices, WebGPU |
| `Xenova/mms-tts-eng` | 36M | `text-to-speech` pipeline | tiny, end-to-end. Swap the id for other languages |
| `Xenova/speecht5_tts` | 144M | `text-to-speech` pipeline | needs the x-vector speaker embedding |

Only Kokoro has a voice list, so `TtsModel.voices` is optional and the pipeline models ignore `voice`.
Bark (a 1B codec LM) is too heavy for a tab.

### 3.4 Text to Audio (music / SFX) — **built, then cut for size**

`Xenova/musicgen-small` is 300M params: **599 MB q8 / 1127 MB fp16**, measured, generating about 50
tokens per second of audio. It is the *only* text-to-audio checkpoint a browser can run. AudioLDM and
Stable Audio are `diffusers` models with no Transformers.js path. So the page could not get cheaper or
gain a lighter entry. The lessons are in [`modules/cut-routes.md`](../modules/cut-routes.md).

If it returns:

- MusicGen needs `MusicgenForConditionalGeneration` **directly**. The `text-to-audio` pipeline throws
  "Missing the following inputs: input_ids" on 4.2.0.
- It fits behind the `TtsSynthesizer` interface, with no new worker.
- Cap the length (it was `MAX_SECONDS = 15`, default 5). Cost is linear in duration, and a user cannot
  tell a slow model from a hung tab.

### 3.5 Audio to Audio (speech enhancement) — shipped on bare ONNX

Engine [`audio/enhance/`](../../frontend/src/audio/enhance/) · hook `useEnhance`.

DeepFilterNet3 (`soniqo/DeepFilterNet3-ONNX`, 2.3M params, 8.3 MB) publishes the neural graph only:
normalised ERB/spectral features in, an ERB mask plus complex deep-filter coefficients out. There is no
`audio-to-audio` pipeline in Transformers.js, so all the DSP around the graph is ours. Its rules (48
kHz, the ORT import, `parseAux`, `SPEC_SCALE`) are in
[`modules/audio.md`](../modules/audio.md#speech-enhancement-audio-to-audio-srcaudioenhance).

Demucs stem separation is large and non-causal: it needs the whole track. Keep it server-side.

### 3.6 Voice Activity Detection — shipped

Module [`audio/vad/`](../../frontend/src/audio/vad/) · hook `useVad`.

| Model | Params | Download | Notes |
|---|---|---|---|
| `onnx-community/silero-vad` | 0.56M | 2.2 MB fp32 (`onnx/model.onnx`) | the standard. Frame-level speech probability, robust to noise and music |
| Energy VAD | none | none | short-time level, no model. The baseline to beat, and it works before any download (`repo: null`) |

- **Silero loads as fp32 on purpose.** 2.2 MB is already small, and an LSTM graph is what q8 export
  bugs hit.
- **The output is a timeline.** The probability sits under the waveform on the same axis.
  [`segments.ts`](../../frontend/src/audio/vad/segments.ts) bridges short gaps (`minSilenceMs = 100`)
  and drops short runs (`minSpeechMs = 250`). Speech dips below any threshold at a stop consonant, so a
  raw mask cuts one phrase into four.
- **The graph's contract** (read off the graph, not the model card): inputs `input` f32`[B,N]`, `state`
  f32`[2,B,128]`, `sr` int64 scalar. Outputs `output` f32`[B,1]` and `stateN`. There is one `state`
  tensor, not `h`/`c`.
- **N is 576: 64 samples of context plus 512.** On jfk.wav, speech reads **0.05** without the context
  and **0.83–0.99** with it.
- **It runs on WASM by design.** A 32 ms frame takes 0.30 ms on the CPU, so a GPU dispatch and readback
  would cost more than the work. The `@slow` spec (`just fe-e2e-vad`, seconds) asserts the backend.

**The live-ASR gate (#55).** `useLiveAsr` re-transcribes the last 30 s on every 1.5 s tick. On silence,
Whisper-base returns `you` in a quiet room and `I'm going to go to the bathroom.` over fan noise. Each
such tick costs about 750 ms of CPU inference. `audio/vad/liveGate.ts` skips them.

`scripts/measure-live-asr-gate.mjs` compared the energy gate with Silero on synthetic takes of JFK plus
silence, with real Silero and real Whisper at every tick:

| Take | Silent ticks (Silero) | Energy skipped | Energy skipped speech |
|---|---|---|---|
| quiet room, −60 dBFS | 14 | 13 | 0 |
| fan, −40 dBFS | 14 | 12 | 0 |
| a 44 s talker who never pauses, over the fan | 0 | 0 | 0 |

- **Energy won.** Every disagreement was safe: energy transcribed a tick Silero called silent (a word's
  tail, or the first tick over a fan before a floor exists). It costs no bytes and under 1 ms a tick.
- **It judges only audio since the last *scored* tick**, with one frame of overlap. A tick dropped
  because another is in flight does not advance the mark, so the next free tick judges what it missed.
- **Known limit:** a sound with no quiet part for the whole window (a held note, a whistle) is its own
  floor and is skipped. Real continuous speech was heard on 29 ticks of 29.
- **The page shows** `no speech — skipped N updates`. The toggle is INPUT: flipping it runs nothing, and
  a take in progress picks it up on the next tick.
- The gate's rules, and how it fails open, are in
  [`modules/audio.md`](../modules/audio.md#speech-recognition-asr).

### 3.7 Audio-Text-to-Text — see the Multimodal guide

Audio LLMs such as Qwen2-Audio have billions of parameters and no browser runtime. The buildable
version is a **cascade**: ASR, then a small text model. It was cut before it was built. The reasons, and
what has changed since, are in [`multimodal.md`](multimodal.md) §3.5.

---

## 4. Feasibility summary

| Task | In-browser? | Model | Best backend | If not |
|---|---|---|---|---|
| **ASR** | Yes, shipped | Whisper-base / Moonshine-tiny | WebGPU (WASM ok) | |
| **Audio classification** | Yes, shipped | AST / wav2vec2-KS / CLAP | WASM or WebGPU | |
| **TTS** | Yes, shipped | Kokoro-82M, MMS-VITS, SpeechT5 | WebGPU (Kokoro) / WASM | Bark → server |
| **Text-to-Audio** | **No**: the one checkpoint is 599 MB at its cheapest | MusicGen-small | | AudioLDM / Stable Audio → server |
| **Audio-to-Audio** | Yes, shipped | DeepFilterNet3 (bare ONNX) | WebGPU / WASM | Demucs, voice conversion → server |
| **Voice Activity Detection** | Yes, shipped | `onnx-community/silero-vad` + an energy baseline | WASM (by design) | |
| **Audio-Text-to-Text** | As a cascade, not built | Whisper + a small LLM | WebGPU | native audio LLMs → server |

Rule of thumb: **discriminative and small** (ASR, classification, VAD, small TTS) runs well in a tab.
**Generative and large** (music, separation, audio LLMs) belongs on a server.

---

## 5. Memory and performance notes

- **Dispose to free memory.** There is no `torch.cuda.empty_cache()`.
- **Quantize for CPU.** `q8` cuts the download and RAM 2–4x on WASM. Use `fp16` on WebGPU.
- **Quote the size once**, in `ModelPicker`, which warns past `LARGE_MODEL_BYTES` (200 MB).
- **A GPU failure after load is a run error, not a silent fallback.** Switching backend quietly would
  make the timings on screen meaningless.
- **Charge the first inference to the load.** It compiles WebGPU shaders and JITs the WASM.
- **Report aggregate progress, never a raw per-file event.** A model has 4–8 files, and the raw payload
  restarts the bar at zero for each. `model/progress.ts` folds them into one monotonic percentage.
- **The cache makes a repeat LOAD cheap, not automatic.** A refresh restores the selection and stays
  `idle`.

---

## 6. Reference

- **Page construction**: [`adding-a-task-page.md`](../guides/adding-a-task-page.md) and
  [`model-page-pattern.md`](../standards/model-page-pattern.md).
- **Recipes**: [`adding-a-model.md`](../guides/adding-a-model.md) §8 (Transformers.js) and §9 (a bare
  ONNX graph).
- **Guards on real weights**: `just fe-e2e-slow` (all `@slow` audio specs), `just fe-e2e-enhance` (SDR on
  DeepFilterNet3), `just fe-e2e-vad` (Silero on jfk.wav), `just fe-e2e-asr-live` (the silence gate),
  `just fe-e2e-models` (every catalogue id).
- **Pipelines used**: `automatic-speech-recognition`, `audio-classification`,
  `zero-shot-audio-classification` and `text-to-speech`.
- **ONNX model hubs**: the `onnx-community/*` and `Xenova/*` orgs. Neither mirrors everything.
