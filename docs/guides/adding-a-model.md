# Guide: Adding a Model

There are two kinds of model here:

- **A custom kernel**: you write the maths as a **WGSL compute shader** in `src/webgpu/`, plus a
  **registry entry** for its metadata. Sections 1 to 7.
- **A pretrained model**: a Hugging Face checkpoint on **Transformers.js / ONNX Runtime Web**, with
  no WGSL. [Section 8](#8-adding-a-pretrained-transformersjs-task), or section 9 for a bare ONNX
  graph.

Read [`cut-routes.md`](../modules/cut-routes.md) first. Background:
[`webgpu-inference.md`](../explanations/webgpu-inference.md). For the page around the model, follow
[`adding-a-task-page.md`](adding-a-task-page.md).

## 1. Write the kernel (frontend)

Add a WGSL compute shader under `frontend/src/webgpu/shaders/`. Follow `matmul.wgsl`:

- Declare inputs and outputs as `@group(0) @binding(n)` storage buffers, and small params as a
  `uniform`.
- Pick a `@workgroup_size(...)` and **guard against out-of-range invocations** with an early
  `return`.

```wgsl
@group(0) @binding(0) var<storage, read> input: array<f32>;
@group(0) @binding(1) var<storage, read_write> output: array<f32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid: vec3<u32>) {
  let i = gid.x;
  if (i >= arrayLength(&input)) { return; }
  output[i] = input[i] * 2.0; // your op here
}
```

### If the data is sparse, gather — don't densify

`gnn_aggregate.wgsl` is a **scaled gather over compressed sparse rows**: one invocation per row,
each walking its own slice of a `colIdx` array.

```wgsl
let start = rowPtr[node];
let end   = rowPtr[node + 1u];
for (var f = 0u; f < dims.nFeat; f = f + 1u) {
  var acc = selfScale * x[base + f];              // the +I term, never stored
  for (var e = start; e < end; e = e + 1u) {
    let j = colIdx[e];
    acc = acc + beta[j] * x[j * dims.nFeat + f];
  }
  out[base + f] = outScale * acc;
}
```

Three silent errors:

- **Index arrays bind as `array<u32>` and must be uploaded as u32.** Through a `Float32Array` view,
  small integers round-trip and any value on a NaN encoding does not. `createStorageBuffer` takes
  either type.
- **Decide once whether the diagonal is stored or added**, and make the data enforce it. Cora's CSR
  holds no self-loops, so the kernel's `+I` cannot double-count. A test asserts that over the
  committed binary.
- **Cross-check against a CPU reference.** A transposed or mis-scaled gather still gives well-formed
  output.

## 2. Wire it into the runtime (frontend)

Import the shader as a string and add a function to `runtime.ts`:

```ts
import myShader from "./shaders/my_kernel.wgsl?raw";
import { releaseBuffer } from "./allocations";
import { createStorageBuffer, createOutputBuffer, readBackFloat32 } from "./buffers";
import { createComputePipeline } from "./pipeline";
import { getGPUDevice } from "./device";

export async function runMyKernel(input: Float32Array): Promise<Float32Array> {
  const device = await getGPUDevice();
  const pipeline = createComputePipeline(device, myShader);

  const inBuf = createStorageBuffer(device, input);
  const outBuf = createOutputBuffer(device, input.byteLength);

  const bindGroup = device.createBindGroup({
    layout: pipeline.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: inBuf } },
      { binding: 1, resource: { buffer: outBuf } },
    ],
  });

  const encoder = device.createCommandEncoder();
  const pass = encoder.beginComputePass();
  pass.setPipeline(pipeline);
  pass.setBindGroup(0, bindGroup);
  pass.dispatchWorkgroups(Math.ceil(input.length / 64));
  pass.end();
  device.queue.submit([encoder.finish()]);

  const result = await readBackFloat32(device, outBuf, input.byteLength);
  [inBuf, outBuf].forEach(releaseBuffer);
  return result;
}
```

- Free buffers with `releaseBuffer()`, not `.destroy()`. The telemetry panel counts GPU bytes from
  that ledger.
- To run it **off the main thread**, add a message type to `worker.ts` and a helper in
  `workerClient.ts` (mirror `matmul` / `runMatmulInWorker`).
- Compare a few outputs with a CPU reference, as `useGpuBenchmark` does. A wrong kernel often still
  runs.

## 3. Register the model (backend)

Use the Django admin (`/admin/` → Model cards) or the API:

```bash
curl -X POST http://localhost:8006/api/registry/models/ \
  -H "Authorization: Bearer <access_token>" \
  -H "Content-Type: application/json" \
  -d '{
    "slug": "my-net",
    "name": "My Net",
    "task": "vision",
    "description": "What it does.",
    "weights_url": "https://cdn.example.com/my-net.safetensors",
    "config": { "entry_point": "main", "input_shape": [1, 3, 224, 224] },
    "license": "MIT",
    "is_public": true
  }'
```

`config` is free-form JSON for the browser runtime: shapes, quantization, WGSL entry point,
tokenizer refs. The **browser** fetches the weights from `weights_url`. Django never serves them.
Fields: [`api-contracts.md`](../standards/api-contracts.md).

## 4. (Optional) Report run metrics

After a run, `POST /api/registry/runs/` with `params` and `metrics` (`latency_ms`, `tokens_per_sec`,
`gflops`, adapter info). Gate the call on `src/lib/features.ts`, because the static site has no API.

## 5. Build the task page

Every task route is **Select → Load → Run → Output**. Do not design a new page shape.

- The contract is [`model-page-pattern.md`](../standards/model-page-pattern.md): two buttons that
  spend (§1.2, §1.6), the hook shape (§3), held input (§4b), `useTaskSlots` and `RunButton` (§4c),
  refresh (§5b).
- The procedure, with hook and route code, is [`adding-a-task-page.md`](adding-a-task-page.md) §6 to
  §8.

For audio, the RUN slot's trigger looks like this:

```tsx
const input = useAudioPick();                 // or useImagePick()

const generate = () => {
  const audio = input.take();                 // a *copy*: the worker detaches it
  if (!audio) return;
  input.clearError();
  void run(audio).catch(() => { /* surfaced in OUTPUT */ });
};
```

**If your task has no weights**, use
[`DeviceStatus`](../../frontend/src/components/model/DeviceStatus.tsx) in the LOAD band. A WGSL
kernel compiles in milliseconds, so it may load without a press. `/tensor` is the reference.

## 6. Visualize the model

Follow [`model-visualization.md`](../standards/model-visualization.md) and its checklist. Drive the
view from the real `ModelCard.config` and weight stream, not a stock diagram. It must still show
structure with no GPU. Reference: `components/training/ModelArchitecture.tsx` + `ModelWeights.tsx`.

## 7. Verify

- `just fe-lint && just fe-build`: kernel imports and types compile.
- `just be-test`: registry endpoints still pass.
- Open `/playground`. Confirm the model is in the catalogue and your kernel runs on the GPU.
- Toggle light and dark, and check the visualization in both.

---

## 8. Adding a pretrained (Transformers.js) task

The model already exists as ONNX on the Hub. The code lives in a modality folder:
`frontend/src/audio/`, `frontend/src/vision/`, `frontend/src/text/` or `frontend/src/multimodal/`.
References: `/image-classification` ([`vision.md`](../roadmaps/vision.md)), `/text-classification`
([`nlp.md`](../roadmaps/nlp.md)) and the audio routes ([`audio.md`](../roadmaps/audio.md)).

Each modality has the same shape: a generic worker, a pure engine and thin task hooks. Only the
payload differs:

- **Audio**: `Float32Array` samples.
- **Vision**: a flattened image. A `RawImage` is a class instance and does not survive
  `postMessage`. See `vision/image.ts`, *Worker transport*.
- **Text**: a string, which crosses as itself. There is no decode step or preprocessing.

The **backend probe and size guardrail are shared**, in `src/model/` (`backend.ts`, `size.ts`).
Import them. Do not copy them.

To add a text task, add its arm to the `TextTask` union and its warm-up args to `warmupArgs()`. Add
the arm with the page, because an arm with no caller is untested. **Every text entry carries
measured `bytes` for both backends**: `loadOpts()` asks for `fp16` on WebGPU, roughly **double** the
`q8` size, enough to cross the ~500 MB bar. `just fe-e2e-models` re-checks the numbers. **`q4` does
not help an encoder**: on every encoder measured, `model_q4.onnx` is *larger* than
`model_quantized.onnx`.

**Pinning `dtypes`.** Leave it unset unless a real measurement says otherwise. In the comment, say
**whether the pin is a measurement or a precaution**. A precaution names the spec that would settle
it. A pinned entry owes **measured** `bytes`, because the params estimate no longer fits. Both
shipped examples are measurements:

- `/image-classification` pins fp32 because q8 MobileNetV4 called a tiger a rattlesnake.
- `/super-resolution` pins `wasm: "fp32"` because q8 Swin2SR scores 27.39 dB, below bicubic's 27.55.
  fp32 scores 27.80.

The four pieces:

**a. Catalogue entry.** Add it to the task's catalogue (`audio/types.ts` for ASR,
`audio/classification.ts`, `audio/tts.ts`). `params`, in millions, drives the **size-before-load
guardrail** in `ModelPicker`, which warns past `LARGE_MODEL_BYTES` (200 MB). The defaults are fp16
on WebGPU and q8 on WASM.

```ts
{
  id: "onnx-community/whisper-base",   // must be ONNX-exported on the Hub
  label: "Whisper base",
  hint: "Timestamps, 99 languages, translate.",
  params: 74,                          // millions: drives the size estimate
}
```

**b. Worker.** For a discriminative task, reuse the **generic pipeline worker**: add the string to
`PipelineTask` in `audio/pipelineTypes.ts` and warm-up args in `pipelineEngine.ts`. Write a
dedicated worker only when the modality differs (TTS is text → audio), a heavy dependency should
bundle separately (kokoro-js), or §10 applies. A dedicated engine mirrors `asrEngine.ts`: a testable
`create…Handler(post, factory, { warmup })` plus a thin `*.worker.ts`. Every engine owes the three
behaviours in [`adding-a-task-page.md` §4](adding-a-task-page.md): one model live
(`disposeQuietly`), warm-up on load, and cloneable, transferred output.

**c. Hook + route.** `usePipeline(task, model)` handles load, progress, correlated runs and
teardown. Wrap it in a task hook that shapes the run args, as `useAudioClassifier.ts` does. The
route must work when the backend is WASM-only.

**d. Taxonomy.** Add the row and its `REAL_ROUTES` entry (`components/layout/taskTaxonomy.ts`). A
row with no route throws at import.

### Three traps these cost us

- **Verify the repo id.** The Hub answers **401** for a repo that does not exist, and the model
  fails at load with "Unauthorized access to file". Unit tests never touch the network. Check with
  `curl -s -o /dev/null -w "%{http_code}" https://huggingface.co/api/models/<id>`, or
  `just fe-e2e-models`.
- **A model that downloads is not a model that runs.** The quantized Whisper, Moonshine, Donut,
  Marian and BART *decoders* cannot open a WASM session on the ONNX Runtime bundled with
  `@huggingface/transformers` 4.2.0 (`qdq_actions.cc:137 … Missing required scale`). It is a
  property of the export, not the architecture: GPT-2's older q8 build fails too, and SmolLM2's
  loads. Try q8. If it fails, pin that graph to fp32
  (`{ encoder_model: "q8", decoder_model_merged: "fp32" }`, which is `SEQ2SEQ_WASM_DTYPES` in
  `model/backend.ts`; ASR uses `asrLoadOpts`) or find a newer export. **Only a real browser load
  catches it.**
- **A model that runs is not a model that is right.** `onnx-community/mobilenetv4_conv_small` at q8
  labels a tiger "sidewinder, horned rattlesnake" at 44%. At fp32 it says "tiger 62%".
  Depthwise-separable convolutions suffer under per-tensor int8, so suspect the whole MobileNet
  family. Only a **known label on a known image** in the `@slow` spec catches it. Pin with
  `dtypes: { wasm: "fp32" }`. The params estimate is then off by 4x.

### Licence: the one fact that can invalidate a finished entry

Every repo an entry downloads needs a row in `MODEL_LICENCES` (`src/model/licences.ts`, #62), keyed
by the **repo**, not the entry. A pair like `/pose` or `/text-ranking` states both.
`licences.test.ts` fails by name until you add it.

- **A mirror's licence is its upstream's.** `Xenova/clip-vit-base-patch32` declares nothing, so
  `from` names `openai/clip-vit-base-patch32`. `hub` is that card's `license:` field verbatim, or
  `null`. `just fe-e2e-models` reads it back and fails on drift.
- **When the card is silent but the authors' code repository licenses the weights** (CLIP, SAM 2,
  ViTPose, FinBERT), set `hub: null`, point `url` at that LICENSE and say so in `via`. When nobody
  states anything, the terms are `unstated`.
- **Restricted terms need a `note`**: one sentence the user can act on. `ModelPicker` renders the
  licence line and badge, so a route wires nothing.
- **Add a new catalogue array to `MODEL_CATALOGUES`** (`src/legal/catalogues.ts`), or `/licences`
  cannot see it. `conventions.test.ts` names the array if you forget.

### Verify

Unit tests mock WebGPU and Web Audio. Cover the engine with a fake pipeline factory, the hook with a
fake `Worker`, and the route's rendering. Then check it for real: run `just fe-dev` over **HTTPS**,
load on WebGPU *and* with WebGPU disabled, and switch models a few times while watching that memory
does not grow.

---

## 9. Adding a custom-ONNX task (no Transformers.js)

Some models publish a bare ONNX graph that takes hand-built features and returns raw outputs. Two
routes do this: `/vad` (Silero VAD, `src/audio/vad/`), ~200 lines, read it first, and
`/audio-to-audio` (DeepFilterNet3, `src/audio/enhance/`), ~600. The page, hook, worker and engine
duties are **unchanged**. Only the layer below the engine differs.

**a. Import ONNX Runtime from the same entry Transformers.js uses.**

```ts
import * as ort from "onnxruntime-web/webgpu";
```

`onnxruntime-web` is pinned to the version `@huggingface/transformers` depends on, so npm keeps one
copy. The **subpath matters too**: the bare entry makes Vite emit a *second* 26 MB WASM asset. Keep
the subpath in `optimizeDeps.include` in `vite.config.ts`. If Vite discovers it mid-session inside a
Worker, it re-optimises and reloads the page mid-load. After a change here, check what ships:

```bash
just fe-build
grep -o "ort-wasm[^\"']*\.wasm" frontend/dist/assets/*.worker-*.js | sort -u
```

**b. Own the pre/post-processing, and treat it as the risky part.** A wrong constant gives plausible
audio with artefacts, not an exception. **Validate against the reference implementation, not your
expectations.** For DeepFilterNet3 that meant running the official `DeepFilterNet` package (its
`libDF` wheel needs Python ≤3.11) on the same input and comparing arrays at each stage. It showed
that the spectrum must carry libDF's `wnorm` scaling (`2 * hop / fft²`), because the unit-norm
feature divides by `sqrt(state)` and is *not* level-invariant. Without it the network sees a signal
~31x too loud and masks clean speech away. Capture the reference arrays as a JSON fixture
(`src/audio/enhance/__fixtures__/`).

**c. Validate the constants file on load, and refuse to run on a mismatch.**
`deepfilter-auxiliary.bin` is 124 KB of untyped float32. `parseAux` asserts band sums, contiguity,
window symmetry and power-complementarity, and throws. The forward matrix is `[481,32]` and the
inverse `[32,481]`. They are stored in *different* orders, and a transposed read still looks like a
valid matrix.

**d. A recurrent graph owns two extra invariants** (`src/audio/vad/vad.ts`). Silero scores one 32 ms
frame at a time and returns a state tensor for the next call.

- **The window is not the frame.** Silero v5 expects 64 samples of preceding context before each
  512-sample frame: 576 in. The dimensions are dynamic, so a bare 512 runs. On the same clip, with
  context, silence reads 0.005 and speech 0.83–0.99. Without it, speech reads 0.05.
- **State is per clip, not per session.** Reset `state` to zeros and the context to silence for
  every take, or the previous clip's tail leaks in.

Read the contract off the graph, not the model card. The `onnx-community/silero-vad` card is four
lines of YAML, and v5 merged v4's separate `h`/`c` inputs into one `state`.

**e. Pick the execution provider deliberately.** Silero is pinned to **WASM**: a window costs 0.30
ms on CPU (about 100x real time), less than a GPU dispatch and readback, and ORT's WebGPU provider
does not cover its LSTM/`If` ops. State the choice in the session module and assert it in the
`@slow` spec.

**f. Add a `@slow` E2E that measures the output.** `e2e/utils/enhance.ts` runs the real graph on a
synthetic noisy clip and asserts the scale-invariant SDR (signal-to-distortion ratio) improves by ≥6
dB. `e2e/specs/webgpu/enhance.spec.ts` repeats it on the GPU. The VAD spec asserts a real speech
*fraction* on a known clip, the only test that would catch a 512-sample window.

---

## 10. When the pipeline is the wrong abstraction

Ask: **is this a plain `pipeline()` call?** If not, the task owns an engine: `engine.ts` (pure,
testable with fakes), `*.worker.ts` (the only file that imports the runtime) and `client.ts` (so the
hook can mock worker creation). Everything above it is unchanged. Six reasons:

**a. The pipeline throws away work you want to keep.** `/zero-shot-image-classification`: the
pipeline re-encodes the labels on every call, though they do not depend on the image.
`src/vision/zeroshot/` drives the two towers separately and caches the text side. You then own the
graph's tail (normalise → scale → softmax) in `scoring.ts`. Read learned constants such as
`logit_scale` out of `model.safetensors`, not the config. A wrong scale fails *silently*: scores
stay in [0, 1] and the ranking is unchanged. Only a comparison with the full graph catches it
(`just fe-e2e-zeroshot`, `e2e/specs/zero-shot-parity.spec.ts`, which imports the *shipped* scoring
module).

**b. The architecture is a split, and the split is the point.** `/mask-generation`:
`src/vision/sam/` runs SAM's encoder once per image and decodes a mask per click. The trap:
`SamModel.forward` computes missing embeddings itself, so omitting them still returns **correct
masks** at full encoder cost on every click. The UI needs *two states*: LOAD is the download,
encoding is the per-image pass.

**c. The pipeline cannot load the model at all.** `ImageToTextPipeline` resolves through
`AutoModelForVision2Seq`, whose registry maps `vision-encoder-decoder`, `idefics3` and `smolvlm`.
Florence-2's type is `florence2`, registered under *image-text-to-text*. MusicGen likewise needed
`MusicgenForConditionalGeneration`. (Both routes were cut for size.) **Check the registry before
writing the hook:**

```bash
grep -n "MODEL_FOR_.*MAPPING_NAMES" -A 20 \
  frontend/node_modules/@huggingface/transformers/src/models/registry.js
```

**d. The task is two models.** `/pose`: a detector finds people, then a pose model runs on each
crop. `src/vision/pose/` holds both live, the one exception to "one model live at a time" within a
worker. It owes three things: the entry quotes the **combined** download, both load together into
one bar, and both are disposed with `Promise.allSettled`, so a teardown that throws does not skip
the larger one. Two models in *two* workers (`/text-ranking`, `/robotics`) also quote the combined
size and use `combineProgress` for the bar, but need no `allSettled`: each engine disposes its own.

**e. The pipeline does not exist.** `/image-text-to-text`: 4.2.0's `SUPPORTED_TASKS` has 25 entries
and this is not one. `src/multimodal/` drives `AutoModelForImageTextToText` + `AutoProcessor`
directly. Check **before** writing the hook:

```bash
node -e "const s=require('fs').readFileSync(
  'frontend/node_modules/@huggingface/transformers/dist/transformers.js','utf8');
  const i=s.indexOf('var SUPPORTED_TASKS');
  console.log([...s.slice(i,i+120000).matchAll(/^\s{2}\"?([a-z0-9-]+)\"?:\s*\{/gm)]
    .map(m=>m[1]).join(', '))"
```

You then own the prompt, through `apply_chat_template`. A hand-built prompt string gives output that
is **subtly degraded, not obviously broken**. Its silent traps:

- `{ type: "image" }` is a *slot* filled positionally from the image list. **N pictures means N
  slots, in the same order.** On `/video-text-to-text`, one slot short attributes every later frame
  to the wrong moment. Derive the count from the list's own length.
- `add_generation_prompt: true` makes the model answer instead of continuing the question.
- `generate` returns **prompt + answer**. Slice off the prompt's tokens before decoding.
- A source over the model's tile size becomes a grid of tiles *plus* a global view, **per frame**.

Name the encode phase in OUTPUT. The `partial` variant carries
`{ stage: "encoding" } | { stage: "generating", text }` (page pattern §2). More in
[`multimodal.md`](../modules/multimodal.md).

**f. The pipeline exists, and does not populate the field you need.** `question-answering` declares
`{ answer, score, start?, end? }` and returns `{ answer, score }`, past a literal
`// TODO add start and end?` in its source. `token-classification` has the same TODO, and 4.2.0 has
no `return_offsets_mapping` anywhere. So **check the fields a pipeline populates, not only that the
task exists**:

```bash
cd frontend && node -e "import('@huggingface/transformers').then(async t => {
  const p = await t.pipeline('question-answering',
    'Xenova/distilbert-base-cased-distilled-squad');
  console.log(await p('Who built it?', 'It was built by Gustave Eiffel in 1889.'));
})"
```

`src/text/qa/` drives `AutoTokenizer` + `AutoModelForQuestionAnswering`. `text/offsets.ts` walks the
tokenizer's pieces along the passage, and **returns `null`, not a guess,** on a mismatch (`[UNK]`, a
lowercasing tokenizer, an accent-stripping normaliser). The page then quotes the answer without a
highlight. `/token-classification` stays on the generic worker and recovers its offsets there,
because only the bookkeeping is missing.

**Transcribe a pipeline step you take over. Do not improve it.** `qa/select.ts` keeps the pipeline's
masking, two softmaxes and `p(start)·p(end)` sweep, with **no maximum answer length** (HF's Python
caps at 15 tokens). On nine question/passage pairs it gives the same answer and the same score to
six decimals.

### The rule these share

Each of the six can **produce plausible output** instead of an error. So each owes a `@slow` spec
that measures a **property**, never a count. "Five rows appeared" passes for all of them.

| Route | What the `@slow` spec asserts |
|---|---|
| `/zero-shot-image-classification` | the split path's numbers against the full graph |
| `/mask-generation` | the mask's **coverage band**: ~0% and ~100% are what a broken coordinate space produces |
| `/pose` | the nose is **above** the ankles |
| `/zero-shot-object-detection` | a present phrase finds boxes and an absent one finds none |
| `/image-features` | an animal's nearest neighbour is an animal |
| `/background-removal` | the matte's **coverage band**: 0% and 100% both render beautifully |
| `/super-resolution` | **PSNR against a ground truth**, beating a bicubic resize |
| `/image-to-3d` | the point count tracks the stride, and sliders re-derive without a run |
| `/image-text-to-text` | a **known answer on a known image** |
| `/visual-question-answering` | the terse answer is **materially shorter in words** than the verbose one, same question and picture |
| `/video-text-to-text` | a **known answer about a known clip**, and reversing the frames is a real **second inference**. Not that the answer changed, which at this size it usually does not |
| `/question-answering` | a **character range** (`data-start`, `data-end`), not a string: "Gustave Eiffel" also passes on the *second* mention of the name |
| `/token-classification` | the marked **characters** per entity type, and that no span text starts with `##` |

A *plain* `pipeline()` call can also carry a risk elsewhere:

- **`/background-removal`: the licence and the samples.** `briaai/RMBG-1.4` is Creative Commons
  **non-commercial**, so the default is Apache-2.0 MODNet. MODNet is a **portrait** matting model
  and returns a near-empty matte on a photo with no person: 0.2% coverage before `PORTRAIT_SAMPLES`
  existed.
- **`/super-resolution`: the arithmetic.** A *run* is many passes, and the tiling and seam blending
  (`vision/tile.ts`) are ours. A mis-assembled upscale looks perfectly sharp, so the pure code has
  an identity round-trip test. The spec **builds its own ground truth**: it crops a sample, halves
  it in the page, uploads that (`setInputFiles({ buffer })`) and scores the 2x output against the
  crop.
