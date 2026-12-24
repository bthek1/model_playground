# Pretrained models and audio (`src/audio/`, `src/model/`)

Part 1 holds the rules every pretrained-model module shares: `src/audio/`, `src/vision/`,
`src/multimodal/` and `src/text/`. Part 2 holds the audio routes.

- Model tables and measurements: [`roadmaps/audio.md`](../roadmaps/audio.md).
- Recipes: [`adding-a-model.md`](../guides/adding-a-model.md) §8 (Transformers.js), §9 (a bare ONNX
  graph) and §10 (no usable pipeline).

## Part 1: rules shared by every pretrained-model module

### Runtimes

- Pretrained checkpoints run on **Transformers.js** (`@huggingface/transformers`, plus `kokoro-js`
  for TTS). Speech enhancement and VAD run on **`onnxruntime-web`** directly.
- Keep both runtimes out of `src/webgpu/`. They never mix with the hand-written kernels.
- **Import ORT as `onnxruntime-web/webgpu`**, the subpath Transformers.js uses. The bare entry adds a
  second 26 MB WASM build. Keep it in `optimizeDeps.include`: if Vite discovers it inside a Worker,
  it re-optimises and reloads the page mid-load.

### Workers and engines

- **One worker per modality, not per task.** Discriminative tasks share `pipeline.worker.ts`, and the
  task string travels in the `load` message. A task owns a worker only when it owns a loop or is not
  a plain `pipeline()` call.
- An engine (`asrEngine`, `pipelineEngine`, `ttsEngine`, `enhanceEngine`, `vadEngine`) is a pure
  message handler that a unit test can drive. Its `*.worker.ts` file is a thin wrapper.
- **Every engine owes three behaviours:**
  1. One model live at a time. Null the reference **first**, then dispose with `disposeQuietly`, so a
     failed teardown cannot leave a stale model live.
  2. Warm-up on load: one throwaway inference before `ready`, posting `{ status: "warmup" }`. A
     warm-up that throws must not fail the load.
  3. Never block the main thread.

### Backend and precision

- **The backend probe and the size guardrail live in `src/model/`** (`backend.ts`, `size.ts`). Never
  write a second probe.
- `loadOpts()` gives fp16 on WebGPU and q8 on WASM.
- **`asrLoadOpts()` keeps the decoder at fp32 on WASM. Do not simplify it.** The quantized Whisper and
  Moonshine decoders cannot open a session on the ONNX Runtime bundled with
  `@huggingface/transformers` 4.2.0 (`qdq_actions.cc:137 … Missing required scale`). A uniform q8
  leaves no CPU path. Test again when ORT updates.
- **The same bug hits other exports.** Try q8. If the session fails naming a `*_merged_0_scale`, use
  `SEQ2SEQ_WASM_DTYPES` from `model/backend.ts`, or find a newer export. Only a real browser load
  catches it. See [`cut-routes.md`](cut-routes.md#findings-that-outlive-the-routes).
- **"In the browser" means the user's hardware, not always the GPU.** Prefer WebGPU, but use the CPU
  where it is faster: `/vad` runs on WASM, and the tabular trees are TypeScript in a Worker. A task
  that needs a server does not qualify.

### The feasibility bar

A task becomes a page only if it passes both tests:

1. It **runs client-side**, on WebGPU or WASM.
2. Its **cheapest usable checkpoint is under about 500 MB**, measured off the Hub.

Test 2 is about the **floor, not the ceiling**. A cheap default plus a gated heavy option is fine. A
page whose every entry is heavy is the failure, and it removed three routes
([`cut-routes.md`](cut-routes.md)).

- **Measure a download. Never estimate it.** Five of six sizes quoted for NLP were wrong. The worst,
  `deberta-v3-base-zeroshot-v2.0`, was quoted at "~180 MB" and is **738.6 MB**: the repo publishes one
  fp32 `model.onnx` and no q8.
- **An official in-repo export is not always a quantized one.**
- **Never infer a seq2seq size from the parameter count.** Sum `encoder_model` and
  `decoder_model_merged` only. The repo also publishes `decoder_model` and `decoder_with_past_model`,
  which the page never loads.
- **Every catalogue entry carries `params`** (millions). `model/size.ts` and `ModelPicker.tsx` quote
  both backends and warn past `LARGE_MODEL_BYTES` (200 MB). Add measured `bytes` when the estimate
  would mislead: ASR's fp32 decoder makes the WASM download about 3x the estimate.
- **Gate a heavy model.** State its size and speed, download nothing before an explicit opt-in, and
  assert zero Hub requests before the click in an E2E spec. A gate is not a substitute for a size
  that fits.
- **Check a model id against the Hub before you ship it.** Two entries once pointed at
  `onnx-community/*` repos that do not exist (401). `just fe-e2e-models` checks every id in seconds.

### Testing

**Unit tests mock the network and ORT, so they cannot catch a broken model.** Two DeepFilterNet DSP
bugs shipped past a green suite. The `@slow` specs that load real weights are the guard.

## Part 2: audio routes

`asr.worker.ts` is separate because it drives the real-time capture loop. `tts.worker.ts` owns all of
text to speech: Kokoro and MMS/SpeechT5 sit behind one `TtsSynthesizer` interface, so a new engine
needs no new worker.

### Speech recognition (`/asr`)

- **Do not render `chunks` straight from the worker.** The live loop transcribes only the last 30 s,
  so the model's timestamps restart at 0 on a longer take. `useLiveAsr`'s `shiftChunks()` adds the
  window start.
- **The silence gate (`audio/vad/liveGate.ts`, #55) uses energy, not Silero.** Without it, every 1.5 s
  tick transcribes silence, and Whisper answers room tone with "you".
- The gate compares **only the audio since the last scored tick** with the **whole window's** floor
  (10th-percentile frame + 12 dB). Judging the whole window stops skipping a second into a take.
  Judging the slice alone reads one sustained vowel as silence.
- It skipped 25 of the 28 silent ticks Silero skipped, and never a speech tick. Silero would add a
  second model, a LOAD and a worker to save three passes.
- **It fails open.** There is no floor under 3 s of take, a scoring error transcribes, and the final
  pass on Stop and `transcribeClip` are never gated.
- The page says when it is skipping, because a still transcript looks like a hang.
- `just fe-e2e-asr-live` is the only end-to-end guard. Chromium's fake mic plays silence → JFK →
  silence into a real Whisper.

### Speech enhancement (`/audio-to-audio`, `src/audio/enhance/`)

Transformers.js has no path for this task. DeepFilterNet3 publishes only the neural graph, so the
STFT, ERB filterbank, feature normalisation, deep filtering and overlap-add are ours.

- **48 kHz, not 16 kHz.** This is the only audio route that differs. Pass `SAMPLE_RATE` to
  `decodeToMono` and `recordMic`. At 16 kHz the page discards the band the model repairs.
- **Validate `deepfilter-auxiliary.bin` on load and refuse to run on a mismatch** (`parseAux`). It is
  124 KB of untyped float32. The forward matrix is `[481,32]` and the inverse is `[32,481]`, and a
  transposed read still looks valid.
- **Wrong DSP fails silently**, so a captured fixture pins it to the official implementation (libDF).
- **Keep `SPEC_SCALE = 2*hop/fft²`.** The unit-norm feature divides by `sqrt(state)` and is not
  level-invariant. Without the scale, the network masks clean speech as noise.
- `just fe-e2e-enhance` measures a real SDR improvement on real weights.

### Voice activity detection (`/vad`, `src/audio/vad/`)

Silero v5 is recurrent: it scores one 32 ms frame and returns a state tensor for the next call.

- **The window is 576 samples, not 512.** Prepend 64 samples of the preceding audio to each frame, as
  upstream's `OnnxWrapper.__call__` does. A bare 512 runs without error and never fires: speech reads
  0.05 instead of 0.9.
- **Reset state and context per clip**, never per session, or the previous take leaks into the next.
- **It is pinned to WASM on purpose** (`audio/vad/session.ts`). A frame takes 0.30 ms on the CPU (about 100x real time), and
  ORT's WebGPU provider does not cover its LSTM and `If` operators.
- **Dragging the threshold never re-runs the model.** `segments.ts` is pure and derives segments on
  the main thread.
- The spec in `e2e/specs/audio-models.spec.ts` asserts a real speech fraction on a known clip.
  Run it with `just fe-e2e-vad`.
