# Pretrained models and audio (`src/audio/`, `src/model/`)

The rules every Transformers.js / ONNX Runtime module shares, then the audio routes. Roadmap: [`docs/roadmaps/audio.md`](../roadmaps/audio.md).

The carve-out from the raw-WebGPU rule: pretrained HF checkpoints (audio ASR/TTS/classification) run
through **Transformers.js** (`@huggingface/transformers`, plus `kokoro-js` for TTS), and two tasks —
speech enhancement and voice activity detection — run on **`onnxruntime-web` directly**. Keep both out of `src/webgpu/` — the
runtimes never mix. See [`docs/guides/adding-a-model.md`](../guides/adding-a-model.md) §8
(Transformers.js) and §9 (a bare ONNX graph) for the full recipes.

- **One worker per modality, not per task.** Discriminative tasks share the generic
  `pipeline.worker.ts` (the task string travels in the `load` message). ASR keeps its own worker (it
  drives the real-time capture loop). `tts.worker.ts` owns the whole **text→speech** modality — Kokoro
  and MMS/SpeechT5 behind one `TtsSynthesizer` interface; it carried MusicGen too until
  `/text-to-audio` was cut, and a fourth worker would still buy nothing. Each engine (`asrEngine`/`pipelineEngine`/`ttsEngine`/`enhanceEngine`/`vadEngine`) is a pure,
  unit-testable message handler; the `*.worker.ts` file is a thin wrapper around it.
- **Every engine owes three behaviours:** *one model live at a time* (null the reference **first**,
  then dispose via `disposeQuietly` — a failed teardown must not leave a stale model live);
  *warm-up on load* (one throwaway inference before `ready`, posting `{ status: "warmup" }`, and never
  failing the load if it throws); and *never block the main thread*.
- **ASR precision is a deliberate special case.** `loadOpts()` = fp16 on WebGPU / q8 on WASM, but ASR
  uses **`asrLoadOpts()`**, which keeps the **decoder at fp32 on WASM**. The quantized
  Whisper/Moonshine decoders cannot open a session on the ONNX Runtime bundled with
  `@huggingface/transformers` 4.2.0 (`qdq_actions.cc:137 … Missing required scale`), so a uniform q8
  breaks the universal fallback entirely. Don't "simplify" it away; re-test when ORT updates.
- **Check a model id against the Hub before shipping it.** Two entries once pointed at
  `onnx-community/*` repos that don't exist (401). `just fe-e2e-models` verifies all of them in seconds.
- **ASR timestamps are take-relative.** The live loop re-transcribes only the tail 30 s, so the
  model's own timestamps restart at 0 on a longer take; `useLiveAsr`'s `shiftChunks()` offsets them
  by the window start before the route renders `m:ss`. Don't render `chunks` straight from the worker.
- **The backend probe and size guardrail are shared, and live in `src/model/`** (`backend.ts`,
  `size.ts`) — they started under `audio/`, and moved rather than being copied when vision arrived.
  Never write a second probe.
- **Size-before-load guardrail:** every catalogue entry carries `params` (millions); `model/size.ts` +
  `components/model/ModelPicker.tsx` quote the download for both backends and warn past
  `LARGE_MODEL_BYTES`. Supply measured `bytes` when the params estimate would mislead — ASR's fp32
  decoder makes the WASM download ~3x the estimate.
- **The roadmaps are filtered by a feasibility bar, and it has two halves.** A task becomes a
  page only if it **runs client-side** *and* its **cheapest usable checkpoint is under ~500 MB**
  (measured off the Hub, never estimated). The size test is about the **floor, not the ceiling**:
  a cheap default plus a gated heavy option is fine; a page whose every entry is heavy is the
  failure, and is what removed `/text-to-audio`, `/image-to-text` and
  `/document-question-answering`. Sweeping the NLP roadmap at that bar removed six models and
  cost no page — every section kept a 23–284 MB default.
- **"In the browser" means the user's hardware, not necessarily the GPU.** Prefer WebGPU
  (`loadOpts()` defaults to it), but a CPU-only path is the right answer when the CPU is
  faster: `/vad` is pinned to WASM because Silero's LSTM/`If` ops have no WebGPU coverage and
  it already runs ~100x real time, and the Tabular roadmap's decision trees are TypeScript in a
  Worker because recursive splits have no matmul to accelerate. A task that needs a *server* is
  the thing that does not qualify.
- **Measure a download; never estimate it.** The NLP sweep found five of six quoted sizes wrong,
  one by 4x *and* recommended as its page's default (`deberta-v3-base-zeroshot-v2.0`: quoted
  "~180 MB", actually **738.6 MB** — the repo publishes one fp32 `model.onnx` and no q8 at all).
  **An official in-repo export is not automatically a quantized one**, and **never infer a
  seq2seq size from the parameter count**: sum `encoder_model` + `decoder_model_merged` only,
  never the alternative `decoder_model` / `decoder_with_past_model` the same repo publishes.
- **Heavy models are gated, not auto-loaded** — state the size and speed cost, download nothing
  until an explicit opt-in, and assert zero Hub requests before the click in an E2E spec. But
  **a gate is not a substitute for a size that fits**: `/text-to-audio` did all of that in front
  of MusicGen and was cut anyway, because a 599 MB minimum was the *whole* page. Gate a heavy
  entry that sits beside light ones; do not gate a page into existence.
- **Audio-to-Audio (`src/audio/enhance/`) has no Transformers.js path at all.** DeepFilterNet3
  publishes the neural graph only — normalised ERB/spectral features in, an ERB mask plus complex
  deep-filter coefficients out — so the STFT, ERB filterbank, feature normalisation, deep filtering
  and overlap-add are ours. Its four standing rules:
  - **48 kHz, not 16 kHz** — the only audio route that isn't. Pass `SAMPLE_RATE` to `decodeToMono` /
    `recordMic`; a 16 kHz assumption leaking in from ASR discards the band the model repairs.
  - **Import ORT as `onnxruntime-web/webgpu`**, the same subpath Transformers.js uses, so Vite emits
    one shared WASM asset (the bare entry adds a second 26 MB build). It is in `optimizeDeps.include`
    too: discovered inside a Worker mid-session, Vite re-optimises and reloads the page mid-load.
  - **Validate `deepfilter-auxiliary.bin` on load and refuse to run on a mismatch** (`parseAux`) —
    124 KB of untyped float32 whose forward matrix is `[481,32]` and inverse `[32,481]`, *different*
    orders, where a transposed read still looks like a valid matrix.
  - **Wrong DSP fails silently**, so it is pinned against the official implementation (libDF) through a
    captured fixture rather than against our own expectations. `SPEC_SCALE = 2*hop/fft²` is
    load-bearing: the unit-norm feature divides by `sqrt(state)` and is *not* level-invariant, so
    dropping it makes the network mask clean speech away as noise.
- **Voice Activity Detection (`src/audio/vad/`) is the other bare-ONNX route, and the only recurrent
  one.** Silero v5 scores one 32 ms frame at a time and hands back a state tensor for the next call.
  Three rules:
  - **The window is 576 samples, not 512** — 64 samples of preceding context are prepended to each
    frame (upstream's `OnnxWrapper.__call__` does the same). Input dims are dynamic, so a bare 512
    runs fine and returns scores that never fire: speech reads 0.05 instead of 0.9.
  - **State and context reset per clip**, never per session, or the previous take leaks into the next.
  - **It is pinned to WASM on purpose, not as a fallback.** 0.30 ms per frame on CPU (~100x real time)
    leaves nothing for a GPU to win, and its LSTM/`If` ops aren't covered by ORT's WebGPU provider.
    The threshold→segment step (`segments.ts`) is pure and runs on the main thread, so dragging the
    threshold re-derives segments without re-running the model.
  - **Its second life is the live-ASR gate (#55), and the gate is *not* Silero.** `useLiveAsr`
    re-transcribed the last 30 s every 1.5 s tick, silence included, and Whisper answers room tone
    with "you". `audio/vad/liveGate.ts` skips a tick whose new audio holds no speech, using the
    energy baseline's arithmetic against the **window's** floor (10th-percentile frame + 12 dB),
    judging **only the audio since the last scored tick**. Judging the whole window stops skipping a
    second into a take, and judging the slice alone reads one sustained vowel as silence. Measured
    (`frontend/scripts/measure-live-asr-gate.mjs`, real Silero + real Whisper per tick): it skipped
    25 of the 28 silent ticks Silero skipped, and never a speech tick, so Silero's second model, LOAD
    and worker would buy three passes. It **fails open**: no floor under 3 s of take, a scoring error
    transcribes, and the final pass on Stop and `transcribeClip` are never gated. The page says
    when it is skipping, because a still transcript is otherwise a hang. `just fe-e2e-asr-live` is
    the only end-to-end guard: Chromium's fake mic plays silence → JFK → silence into a real Whisper.
- **Unit tests mock the network and ORT, so they cannot catch a broken model.** Both DeepFilterNet
  bugs above shipped past a green suite, and a 512-sample VAD window would too. The `@slow` E2E specs
  (`e2e/specs/audio-models.spec.ts`) are the guard; `just fe-e2e-enhance` additionally measures a real
  SDR improvement for the enhancement route, and the VAD spec asserts a real speech fraction on a
  known clip.
