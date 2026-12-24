# How to Add a Task Page

This is the procedure for turning a task into a **Model Playground** route that runs a model in the
browser, on the user's own GPU or CPU.

| Page | Holds |
|---|---|
| This one | the steps, in order |
| [`model-page-pattern.md`](../standards/model-page-pattern.md) | the page contract: state machines, hook shape, slots, testids |
| [`adding-a-model.md`](adding-a-model.md) | kernels, checkpoints, licences and engines |
| [`../roadmaps/`](../roadmaps/) | per category: verified checkpoints, sizes, what shipped, what was ruled out and why |

Every task in [`taskTaxonomy.ts`](../../frontend/src/components/layout/taskTaxonomy.ts) has a page.
The sidebar lists nothing else (#59). A Hugging Face task that is absent is either unbuilt or ruled
out in its roadmap. The model research came from a separate collection of Python notebooks.
**Nothing in this repo depends on it.**

---

## 0. First decide whether it belongs in the browser at all

Do this step first. Skipping it costs a week. Weights download into the tab and run there. Django
has no GPU role. Ask, in order:

1. **Does a browser-runnable checkpoint exist?** In practice, an ONNX export under
   `onnx-community/*`, `Xenova/*` or the model's own repo. If the only weights are PyTorch,
   exporting them is its own project.
2. **What does the cheapest usable entry cost, and is there a second one?** The bar is **about 500
   MB for the cheapest entry**. Any single entry has a ceiling of roughly 1 GB in the quantization
   you ship, which `model/size.test.ts` asserts. Past about 2B parameters at `q4`, a load is slow
   and may kill the tab. Past `LARGE_MODEL_BYTES` (200 MB, `model/size.ts`) the warning is
   mandatory.
3. **Is it discriminative, or at worst a small generator?** Classification, detection, segmentation,
   embedding, ASR and small TTS run well. Latent diffusion, video generation and 7B multimodal LLMs
   do not.
4. **May the public be offered it, and on what terms?** (#62) Read the licence, the **upstream's**
   for a mirror. A non-commercial, custom or unstated licence may ship beside a permissive default
   but must never *be* the default (the `/background-removal` precedent, #24). A card that states
   nothing is "all rights reserved", so prefer another checkpoint. See [`adding-a-model.md`
   §8](adding-a-model.md).

If any of the first three is no, add a row with the reason to the roadmap's feasibility table and
keep the task out of the sidebar. **A documented "server-side, and here is the reason" is a finished
piece of work.**

For question 1, a "no" has two causes. A missing *export* (`/time-series-forecasting`'s two
foundation forecasters) is not fixed by quantization. A *size* problem may be solved later by a
smaller checkpoint. Say which you found, and date it.

### One whole category answers all three questions vacuously, and needs a different bar

The Tabular rows (`/tabular-classification`, `/tabular-regression`, `/time-series-forecasting`) have
no checkpoint. The model is fitted in the tab, so the bar is whether the *fit* fits. Measured on 20
columns and 2 classes, in Node, against the CPU-reference matmul:

| rows | forest 60×d8 | boosting 120×d4 | boosting 120×d6 | logistic 30ep | MLP 40ep |
|---|---|---|---|---|---|
| 10 000 | 1.0 s | 1.7 s | **3.0 s** | 0.14 s | 1.8 s |
| 50 000 | 4.6 s | 7.7 s | **12.2 s** | 0.71 s | 9.2 s |
| 200 000 | 16.9 s | 31.4 s | **51.0 s** | 3.20 s | 38.0 s |

That set `MAX_ROWS` to 50 000 and capped boosting's depth at 6
([`tabular/limits.ts`](../../frontend/src/tabular/limits.ts)).

For Reinforcement Learning the resource is *step rate*. The roadmap assumed WGSL policy networks.
Phase 0 of
#51 measured ~15 M Q-learning steps/s and ~400 k policy forwards/s on the CPU, against ~66/s through the GPU
matmul. So `src/rl/` has no GPU code ([`rl/limits.ts`](../../frontend/src/rl/limits.ts),
[`rl.md`](../roadmaps/rl.md) §0).

**Before you design a page, work out which resource it spends, and measure that one.**

### Question 2 has teeth, and three shipped routes proved it

These routes worked and were **cut for size**, because *every* checkpoint they had was heavy:

| route | cheapest option | why there was no second |
|---|---|---|
| `/text-to-audio` | 599 MB (WASM); 1127 MB on WebGPU | MusicGen-small is the only browser music model; AudioLDM and Stable Audio are `diffusers` |
| `/image-to-text` | 482 MB (vit-gpt2); Florence-2 is 544 MB | BLIP's only mirror ships the wrong layout, GOT-OCR has no export |
| `/document-question-answering` | 411 MB (WebGPU); 597 MB on WASM | the pipeline hardcodes Donut's prompt, so another architecture is prompted with tokens it has never seen |

**A gate is not a substitute for a size that fits.** All three stated the cost and downloaded
nothing before a click. A 50 MB default with a 1 GB option behind a gate is fine. A page whose floor
is 400 MB is not. See [`cut-routes.md`](../modules/cut-routes.md).

### Measure the size, never estimate it

Read the blob listing: `https://huggingface.co/api/models/<id>?blobs=true`. A sweep of the NLP
roadmap found five of six quoted sizes wrong.

- **An official ONNX export is not automatically quantized.**
  `MoritzLaurer/deberta-v3-base-zeroshot-v2.0` was quoted at "~180 MB". It publishes one fp32
  `onnx/model.onnx` of **738.6 MB**.
- **Never infer a seq2seq download from the parameter count.** A repo publishes alternative decoders
  (`decoder_model`, `decoder_with_past_model`, `decoder_model_merged`) and only the merged one
  loads. Sum `encoder_model` + `decoder_model_merged`. Summing the directory turns
  `Xenova/LaMini-Flan-T5-783M` from 822.7 MB into over 1.7 GB.
- **Count external `.onnx_data` files.** Summing only the `.onnx` stubs measures a 1373 MB model at
  1.2 **MB**.

### "In the browser" means the user's hardware, not necessarily the GPU

Prefer WebGPU. `loadOpts()` defaults to it. A **CPU-only path is right when the CPU is the better
choice**:

- `/vad` is pinned to WASM. ORT's WebGPU provider does not cover Silero v5's LSTM and `If`
  operators, and the CPU already runs at ~100x real time.
- The tabular decision trees are recursive splits with no linear algebra, so they are TypeScript in
  a Worker.

A task that needs a server does not qualify.

A task with no ONNX export can still be a page if the maths is small enough to write as WGSL
([`frontend/src/webgpu/`](../../frontend/src/webgpu/)). `/training`, `/tensor` and the graph pages
exist this way. **Keep the two runtimes apart**: no Transformers.js or ONNX Runtime Web in
`src/webgpu/`.

---

## 1. Pin down four facts

| Fact | Where to find it | Why the page needs it |
|---|---|---|
| **Task string** | the category roadmap, then the model card on the Hub | the Transformers.js task verbatim; it travels in the worker's `load` message |
| **Checkpoint** | the category roadmap (browser id, not the PyTorch one) | the catalogue entry's `id`, and `ModelCard.slug` on the backend |
| **Input contract** | `preprocessor_config.json` in the model's own repo | sample rate, image size, colour order, normalisation. Silent wrongness lives here |
| **Output shape** | the pipeline's **observed** return value | decides what `OutputPanel` renders |

**Do not hand-roll preprocessing.** `AutoProcessor.from_pretrained(id)` reads the model's own
`preprocessor_config.json`. Two DSP bugs in `audio/enhance/` passed a green suite, and that route
hand-rolls only because DeepFilterNet3 publishes no processor.

**The declared output shape is a claim about the type, not the runtime.** `question-answering`
declares `start` and `end` as optional and never populates them. `token-classification` does the
same. `result.start` type-checks and is `undefined`, so every span is dropped and the page looks
like a model that found nothing. The unit suite and the mocked E2E run both miss it. Print one real
result before you design OUTPUT:

```bash
cd frontend && node -e "import('@huggingface/transformers').then(async t => {
  const p = await t.pipeline('<task>', '<id>');
  console.dir(await p(/* a real input */), { depth: null });
})"
```

If a field is missing, that is reason **f** in [`adding-a-model.md` §10](adding-a-model.md).

**The output shape decides the layout.** A label list is a bar chart, boxes are a canvas overlay, a
depth map is a colourised canvas, a caption is a paragraph. Sketch it before the worker code. Start
from [`components/viz/`](../../frontend/src/components/viz/) and
[`model-visualization.md`](../standards/model-visualization.md).

---

## 2. Resolve a browser checkpoint, and verify it

The upstream checkpoint is rarely the one you ship: `microsoft/resnet-50` is PyTorch, the browser
wants `Xenova/resnet-50`. The category roadmap lists the mapping. **Verify the repo before writing
any UI:**

```bash
# does the repo exist, and does it carry ONNX weights?
curl -s "https://huggingface.co/api/models/onnx-community/depth-anything-v2-small" \
  | python3 -c "import sys,json; d=json.load(sys.stdin); \
      print([s['rfilename'] for s in d['siblings'] if s['rfilename'].endswith('.onnx')])"
```

```bash
just fe-e2e-models   # every catalogue id: seconds, no downloads, fails loudly on a dead id
```

That recipe runs [`e2e/specs/model-ids.spec.ts`](../../frontend/e2e/specs/model-ids.spec.ts), which
imports the catalogue modules. **Add your catalogue to its imports in the same commit as the page.**
Two `onnx-community/*` ids that return 401 once reached the app because nothing checked them.

### Choosing the precision

`loadOpts(backend)` in [`model/backend.ts`](../../frontend/src/model/backend.ts) returns the first
and third rows:

| Backend | `dtype` | Notes |
|---|---|---|
| WebGPU | `fp16` | the analogue of PyTorch half precision |
| WebGPU, large generative models | `q4f16` | 4-bit weights, fp16 compute |
| WASM (CPU) | `q8` | 2 to 4 times smaller download and RAM. `q4` when even that is too big, for a decoder only |

- **A quantized export can be wrong and not say so**, and a quantized decoder may not open a WASM
  session at all (`Missing required scale`). Both traps and the `dtypes` pin are in
  [`adding-a-model.md` §8](adding-a-model.md).
- Quote the **download size in the chosen dtype**, not the parameter count. `sizeEstimate()` in
  [`model/size.ts`](../../frontend/src/model/size.ts) quotes both backends, because the picker runs
  before a backend is resolved.

---

## 3. Pick the worker: one per modality, never one per task

Ask two questions.

1. **Is this a plain `pipeline()` call?** Most are. They ride the modality's generic worker with the
   task string in the `load` message. If not, the task owns an engine. The six reasons are in
   [`adding-a-model.md` §10](adding-a-model.md).
2. **Does it load through the same runtime, with the same input decode path, as an existing
   worker?** If yes, create no new file.

| Your task | Worker | New file? |
|---|---|---|
| A generic pipeline over an existing modality | [`audio/pipeline.worker.ts`](../../frontend/src/audio/pipeline.worker.ts), [`vision/vision.worker.ts`](../../frontend/src/vision/vision.worker.ts) or [`text/pipeline.worker.ts`](../../frontend/src/text/pipeline.worker.ts) | no, extend its task union (`audio/pipelineTypes.ts` is the model) |
| A generic pipeline over a *new* modality | a new `src/<modality>/pipeline.worker.ts` | yes, once per modality |
| Anything that owns a capture or generation loop | its own worker (`audio/asr.worker.ts`, `text/textgen.worker.ts`) | yes, loops are stateful |
| Bare `onnxruntime-web` with hand-written pre/post | its own worker | yes: `audio/enhance/`, or `audio/vad/`, the smaller one |
| A model the pipeline cannot drive, or a split worth exploiting | its own worker (`vision/sam/`, `vision/zeroshot/`, `text/qa/`, `multimodal/`) | yes, see `adding-a-model.md` §10 |
| Two models that run as one step | its own worker | yes: `vision/pose/`, a documented exception |
| Hand-written WGSL | `webgpu/worker.ts` | no, add a shader and a pipeline |

Every worker duplicates the load/progress/cancel protocol, so each one is a place to drift. They
stay maintainable because all speak `ModelRequest`/`ModelResponse`. A dedicated engine still covers
one modality-shaped problem, not one model: `tts.worker.ts` drives Kokoro and MMS/SpeechT5 behind
one `TtsSynthesizer`.

---

## 4. Write the engine, not the worker

The worker is a `postMessage` shell. The logic goes in a plain module that imports nothing from
`self`, so a unit test can reach it. Mirror
[`audio/pipelineEngine.ts`](../../frontend/src/audio/pipelineEngine.ts): a test drives
`createPipelineHandler(post, factory)` with a fake factory and no download.

```ts
// src/vision/visionEngine.ts
import { loadOpts, pickBackend } from "@/model/backend";   // the probe is shared

export function createVisionHandler(post: Post, factory: PipelineFactory) {
  let model: CallablePipeline | null = null;

  return async function handle(msg: VisionRequest) {
    if (msg.type === "load") {
      // 1. one model live at a time: null the reference BEFORE disposing, so a
      //    failed teardown can never leave a stale model live.
      const previous = model;
      model = null;
      await disposeQuietly(previous);

      // 2. the backend is resolved here, once, and reported with `ready`.
      const backend = msg.backend ?? (await pickBackend());
      const opts = loadOpts(backend);
      model = await factory(msg.task, msg.model, {
        ...opts,
        progress_callback: (p) => post({ type: "progress", progress: p }),
      });

      // 3. warm up: the first inference compiles WebGPU shaders and JITs the
      //    WASM. A warm-up error is a slow page, not a broken one.
      post({ type: "progress", progress: { status: "warmup" } });
      try {
        await model(blankImage(64, 64));
      } catch { /* warm-up is best effort */ }

      post({ type: "ready", model: msg.model, backend: opts.device });
    }
    // "run" branch: id-correlated, see §5.
  };
}
```

**Every engine owes three behaviours:**

1. **One model live at a time.** Null the reference first, then dispose. A leaked session is a
   leaked GPU context, and the next load runs the tab out of memory.
2. **Warm up on load, and never fail the load because of it.** A cold first inference is seconds of
   shader compilation. Post `{ status: "warmup" }` so LOAD can label the phase.
3. **Return structured-cloneable data.** Transfer `ArrayBuffer`s. Never post a session, a canvas or
   a class instance.

---

## 5. Wrap it in the worker

It wires the engine to `self` and supplies the real pipeline factory. Nothing else.

```ts
// src/vision/vision.worker.ts
import { pipeline } from "@huggingface/transformers";

import { createVisionHandler } from "./visionEngine";
import type { VisionRequest, VisionResponse } from "./visionTypes";

// Avoid `/// <reference lib="webworker" />`: it collides with the app's DOM
// lib. Narrow `self` to what is actually used, as `pipeline.worker.ts` does.
const ctx = self as unknown as {
  onmessage: ((e: MessageEvent<VisionRequest>) => void) | null;
  postMessage: (m: VisionResponse, transfer?: Transferable[]) => void;
};

const handle = createVisionHandler(
  (m, transfer) => ctx.postMessage(m, transfer),
  (task, model, opts) => pipeline(task, model, opts),
);

ctx.onmessage = (e) => void handle(e.data);
```

**Check that your result can cross the boundary.** A Transformers.js `Tensor` exposes `data` and
`dims` as prototype getters, so posting one throws `#<_Tensor> could not be cloned`. Run results
through `toCloneable` ([`model/serialize.ts`](../../frontend/src/model/serialize.ts)). Mocks hide
this. **Only a real load shows it**, so write the `@slow` spec before you believe the page works.

**Do not invent a message envelope.** Use [`ModelRequest`/`ModelResponse` in
`model/types.ts`](../../frontend/src/model/types.ts). Only the payloads are task-specific:

```ts
export type VisionRequest = ModelRequest<
  { task: VisionTask; model: string; opts?: LoadOpts },   // load
  { input: RawImageData; args?: unknown[] }               // run
>;
export type VisionResponse = ModelResponse<VisionResult>;
//  → { type: "progress"; progress }
//  | { type: "ready"; model; backend }
//  | { type: "partial"; id; partial }     // only for a worker that streams
//  | { type: "result"; id; result }
//  | { type: "error"; id?; error }
```

- An error **with** an `id` is a request failure and `status` stays `ready`. **Without** one it is a
  load failure. Get it backwards and one bad input drops the page to an error screen with the model
  still loaded.
- The worker does *not* aggregate progress. It forwards the raw per-file callback, and
  `model/progress.ts` on the main thread makes one percentage.

---

## 6. The hook is a wrapper, not a place for logic

`src/model/useModelWorker.ts` owns both state machines. A task hook picks the worker and names the
messages:

```ts
// src/hooks/useDepth.ts
import { createVisionWorker } from "@/vision/visionClient";
import { useModelWorker } from "@/model/useModelWorker";

export function useDepth(model: string, autoLoad = false) {
  const worker = useModelWorker<DepthResult>({
    createWorker: createVisionWorker,       // isolated so tests can mock it
    key: `depth-estimation:${model}`,       // changing it tears the worker down
    loadMessage: { task: "depth-estimation", model },
    autoLoad,                               // false for anything that downloads
    notReadyMessage: "Vision worker not ready",
  });

  const run = useCallback(
    (input: RawImageData) => worker.run({ input }, [input.data.buffer]),
    [worker.run],
  );
  return { ...worker, run };
}
```

- `createWorker` lives in its own module, as in
  [`audio/pipelineClient.ts`](../../frontend/src/audio/pipelineClient.ts), so tests can mock it.
  `import.meta.url` and `new Worker` do not resolve under happy-dom.
- Return the [§3 contract](../standards/model-page-pattern.md#3-the-hook-contract) **verbatim**.
  [`useEnhance`](../../frontend/src/hooks/useEnhance.ts) is the reference. Do not alias `run`.
- State you want to add to a task hook almost always belongs in `useModelWorker`.

---

## 7. Build the route out of the four slots

The page is `ModelPage` plus four slot components, passed as **named props**. A route cannot reorder
them, drop OUTPUT or add a fifth stage. Read
[`model-page-pattern.md`](../standards/model-page-pattern.md) for the rules on slots, layout, held
input (§4b) and which band a control belongs in (§7).

**For a vision route, the input half is already written:**

| You need | Use |
|---|---|
| File / drop / sample decoding, and the object-URL lifecycle | [`useImagePick`](../../frontend/src/hooks/useImagePick.ts) |
| A live camera: open → grab → `downscale` → one frame in flight | [`useCameraFrames`](../../frontend/src/hooks/useCameraFrames.ts) |
| The RUN slot's preview, dropzone, samples and camera toggle | [`ImageSourcePanel`](../../frontend/src/components/vision/ImageSourcePanel.tsx) |
| A canvas at the source's resolution, painted by a callback | [`OverlayCanvas`](../../frontend/src/components/vision/OverlayCanvas.tsx) |

- `ImageSourcePanel` renders the **input** only. Boxes, a depth map or masks are a *result* and go
  in OUTPUT.
- A control that only *filters* a result derives it on the main thread. Ask the model once, at a low
  floor.
- Anything drawn from a downscaled inference frame must be mapped back to the source
  (`scaleDetections`).

```tsx
// src/routes/depth-estimation.tsx
function DepthPage() {
  const session = useModelSelection({
    routeKey: "depth-estimation",           // namespaces the persisted selection
    models: DEPTH_MODELS,
    fallback: DEPTH_MODELS[0],
  });
  const task = useDepth(session.model.id);   // no autoLoad: the default is `idle`
  const input = useImagePick();

  // Picker + status props to spread, the cache re-probe on `ready`, and the
  // error split: a load error is inside `slots.status`, a run error is OUTPUT's.
  const slots = useTaskSlots(session, task, {
    models: DEPTH_MODELS,
    busy: task.running || input.preparing !== null,
  });

  const estimate = () => {
    if (!input.picked) return;
    return task.run(input.picked.image);   // RunButton swallows the rejection
  };

  return (
    <ModelPage
      icon={Mountain}
      title="Depth Estimation"
      copy={copy}   // src/seo/copy/depth.ts: the tagline + "About this page"
      description="A single forward pass in a Web Worker. The picture is never uploaded."
      select={<ModelPicker {...slots.picker} />}
      load={<ModelStatus {...slots.status} />}
      run={
        <InputPanel
          ready={task.ready}
          error={input.error}
          controls={
            <RunButton
              icon={Mountain}
              running={task.running}
              runningLabel="Estimating…"
              onRun={estimate}
              disabled={!task.ready || task.running || !input.picked}
            >
              Estimate depth
            </RunButton>
          }
        >
          …
        </InputPanel>
      }
      output={<OutputPanel … error={slots.runError} />}
    />
  );
}
```

`useModelSelection` has **no `autoLoad` to give you**. It cannot start a load. Do not hold the model
in a route-local `useState`, or the choice dies on every reload.

Tests assert four rules, all specified in the contract:

1. Nothing downloads until LOAD is pressed, not even on a cache hit.
2. Nothing runs until GENERATE is pressed. Choosing an input or editing a parameter stops in the
   INPUT band.
3. A refresh restores the selection, not the session and not the load.
4. `ModelPage` owns the layout. Add no grid of your own, and give any nested scroller
   `min-h-0 min-w-0`.

---

## 8. Register the route in the taxonomy and the registry

**The frontend catalogue.** The page reads this one. One module per task, beside the worker, shaped
like [`audio/classification.ts`](../../frontend/src/audio/classification.ts):

```ts
// CatalogueEntry (model/catalogue.ts) already carries the fields every entry has:
//   id       the Hub id, verified. This is what `just fe-e2e-models` checks
//   label    what the picker shows
//   hint     one line: what makes this model different from its neighbour
//   params   millions. Drives the size estimate in `model/size.ts`
//   bytes?   per-backend override, when the estimate would mislead
//   backends? only when a backend genuinely cannot run it
export interface DepthModel extends CatalogueEntry {
  graphs?: readonly string[];   // ONNX base names, when the repo has no `model.onnx`
  // …and whatever else is specific to the task
}
export const DEPTH_MODELS: DepthModel[] = [ /* … */ ];
export const DEFAULT_DEPTH_MODEL = DEPTH_MODELS[0].id;
```

- Extend `CatalogueEntry`, or the modality's `VisionModel`/`TextModel`. A type may *narrow* a field
  (text requires `bytes`) but never redefine it.
- Look entries up with `useCatalogueEntry(DEPTH_MODELS, model)`. It falls back to the first entry
  for an unknown id.
- `graphs` names the files the model downloads, so the id spec checks the right one. CLIP as a
  feature extractor loads `vision_model.onnx`, SAM ships two graphs, a VLM three.
- `backends` makes `ModelPicker` grey out a row with a reason, instead of failing 275 MB into a
  download. Declare it only when the limit is real.
- Supply measured `bytes` when the params estimate is off by more than a little. ASR's fp32 WASM
  decoder makes the real download about three times the estimate.
- Add each repo to `MODEL_LICENCES` and a new array to `MODEL_CATALOGUES` ([`adding-a-model.md`
  §8](adding-a-model.md)).

**The frontend taxonomy.** In
[`components/layout/taskTaxonomy.ts`](../../frontend/src/components/layout/taskTaxonomy.ts), add the
task label **with a description** (70–160 characters: what the page does and what runs it) **and** a
`REAL_ROUTES` entry keyed by the slugified label. `task()` throws on a label with no route. The
description is also the meta description, the home page line and the search snippet (#64, #65).

**The edge.** Add the route to `ROUTES` in `infra/site/spa-rewrite.js`. `src/seo/edgeRoutes.test.ts`
fails by name until you do. Any path not listed there gets a 404 on the static site.

**The page's own words (#71).** Without these the build throws and `conventions.test.ts` fails by
name:

- a search title in [`src/seo/titles.ts`](../../frontend/src/seo/titles.ts), ≤ 51 characters, in the
  words people search with;
- `src/seo/copy/<route>.ts` with a `tagline`, two to four `about` paragraphs (120–320 words: the
  task, the models and their **measured** sizes, what runs where, what the page cannot do) and the
  `aliases` people search for. Each alias must appear in that text;
- the registration in `src/seo/copy/index.ts`, and `copy={copy}` on `ModelPage`. The tagline opens
  the header, so `description` holds only what follows it.

**Its share card (#72).** Run `npm run og` (`just fe-og`) and commit `public/og/<route>.jpg`.
`src/seo/render.test.ts` fails by name until you do. Re-run it when the heading or description
changes. If a note in `src/notes/meta.ts` covers something the page demonstrates, add the route to
its `related`.

**The backend registry**, optionally. One `ModelCard` per checkpoint. `task` is a **fixed choice
set** (`llm` · `vision` · `embedding` · `audio` · `custom`,
[`backend/apps/registry/models.py`](../../backend/apps/registry/models.py)), *not* the
Transformers.js string. The precise task goes in `config`:

```jsonc
{
  "slug": "depth-anything-v2-small",
  "name": "Depth Anything V2 Small",
  "task": "vision",                        // ModelTask choice, not the pipeline task
  "description": "Relative depth from a single image.",
  "weights_url": "https://huggingface.co/onnx-community/depth-anything-v2-small",
  "config": {                              // free-form; the browser runtime reads it
    "pipeline": "depth-estimation",
    "dtype": { "webgpu": "fp16", "wasm": "q8" }
  },
  "size_bytes": 99000000,
  "license": "apache-2.0"
}
```

The backend never sees the weights or the input. `InferenceRun` can record latency, throughput and
the GPU adapter after a run. If you change an endpoint, update
[`api-contracts.md`](../standards/api-contracts.md) in the same commit.

---

## 9. Tests: the same contract on every page

The full list of what to assert, the testid table and the shared harness are in
[`model-page-pattern.md` §8](../standards/model-page-pattern.md). In short:

```tsx
const base = idleTask<UseNerResult>({ run: vi.fn(), result: null, … });
const Page = routeComponent(await import("@/routes/token-classification"));

describe("/token-classification", () => {
  describeTaskPageContract({
    render: renderPage, hook: useNer, base,
    setState: (st) => { mockState = st; },
    trigger: /find entities/i,
  });
  it("choosing a sample runs nothing", () => { … });   // stays local, always
});
```

**Vitest** (`src/__tests__/routes/`), with network and ONNX Runtime mocked:

- `describeTaskPageContract()` from [`src/test/taskPage.tsx`](../../frontend/src/test/taskPage.tsx)
  covers arrival, LOAD, the four slots, gating and error slots. `conventions.test.ts` fails a route
  that skips it.
- You write the rest: the refresh case, **choosing an input runs nothing**, **the input survives its
  run**, and which controls re-derive and which re-run.
- Test the engine's maths directly, with no worker.
- Test the catalogue's invariants. `vision/pose/types.test.ts` asserts each pair's quoted download
  **is the sum of its two halves**.
- For the hook, assert **which model id reached the pipeline**, across every catalogue entry.

**Playwright, mocked API (the default suite):** routing, the app shell, browser auth, the WebGPU
probe and page layout. Add the page to
[`e2e/specs/model-page.spec.ts`](../../frontend/e2e/specs/model-page.spec.ts).

**Playwright `@slow`, real downloads:** the only layer that catches a broken model. **Assert a
property, never a count**: a mask's coverage band, a nose above the ankles, a phrase that finds
nothing. The properties per route are in [`adding-a-model.md` §10](adding-a-model.md) and
[`e2e-testing.md`](e2e-testing.md).

Three traps:

- Import `test`/`expect` from `e2e/fixtures/base`, never from `@playwright/test`.
- **Never route-match every `/api/` URL** with a bare double-wildcard pattern. It also matches the
  `/src/api/*` module URLs, and the app never boots.
- **Keep `test.include` / `test.exclude` in `vite.config.ts` pinned to `src/`**, or Vitest swallows
  the E2E specs.

---

## 10. Write the docs in the same commit

1. The category roadmap in [`../roadmaps/`](../roadmaps/): its status table points at the route. A
   category with no route yet keeps its roadmap as a GitHub issue
   ([`documentation.md`](../standards/documentation.md)).
2. The module page in [`../modules/`](../modules/), for any rule, trap or measurement you found.
3. [`model-page-pattern.md`](../standards/model-page-pattern.md), for a new slot behaviour or
   testid.
4. [`api-contracts.md`](../standards/api-contracts.md), if you touched an endpoint.

Anything that touches more than one file gets a **plan issue first**, phased, with a Testing
section. The work lands on `develop`, with no branch of its own. The issue closes when every phase
is done there and tests are green. Merging to `main` is a separate release.

---

## Appendix A: the Python-to-browser phrasebook

| Python | Browser (TypeScript) |
|---|---|
| `pipeline("task", id, torch_dtype=torch.float16, device_map="auto")` | `pipeline("task", id, { device: "webgpu", dtype: "fp16" })` |
| `AutoProcessor.from_pretrained(id)` | `AutoProcessor.from_pretrained(id)`, same JSON, same constants |
| `Image.open(path)` | `RawImage.fromURL(url)` or `RawImage.fromCanvas(canvas)` |
| `librosa.load(path, sr=16000)` | `decodeToMono(buf)` in [`audio/io.ts`](../../frontend/src/audio/io.ts) |
| `cv2.VideoCapture(0)` | `navigator.mediaDevices.getUserMedia({ video: true })` into a `<video>` |
| a local `hf_cache` directory | Cache Storage: automatic, survives reloads, works offline; probed by `model/cache.ts` |
| `del model; free_memory()` | `await model.dispose()` after nulling the reference |
| `torch.cuda.empty_cache()` | no equivalent. Disposing is the whole mechanism |
| `malloc_trim(0)` | no equivalent, and no need |
| `%%time` around a cell | `loadedInMs` from the hook, or `performance.now()` |
| "run the cells above first" guard | the `idle` state plus disabled run controls |

---

## Appendix B: the checklist

The page contract has its own checklist in [`model-page-pattern.md`
§9](../standards/model-page-pattern.md). This one covers the rest.

```
[ ] Triaged: browser-runnable checkpoint, cheapest entry under ~500 MB, not a diffusion model
[ ] Four facts extracted: task string, checkpoint, input contract, output shape
[ ] Output shape *observed* from one real run, not read off the pipeline's types
[ ] Browser id verified against the Hub; catalogue imported by model-ids.spec.ts
[ ] Licence read off the card (the upstream's, for a mirror) and added to
    MODEL_LICENCES; a new catalogue array added to MODEL_CATALOGUES (legal/catalogues.ts)
[ ] dtype chosen per backend, measured download size (not param count) quoted
[ ] Is it a plain pipeline() call? If not, engine + worker + client (adding-a-model §10)
[ ] Worker chosen by modality; no new worker without a reason
[ ] Envelope reused from `model/types.ts`; error `id` discriminates load vs run
[ ] Engine is a pure module: one model live, warm-up on load, cloneable output
[ ] Page contract checklist done (model-page-pattern §9); no autoLoad argument
[ ] Task row (label + description) + REAL_ROUTES entry; route in spa-rewrite.js's ROUTES
[ ] Search title in seo/titles.ts; seo/copy/<route>.ts written, registered in
    seo/copy/index.ts and passed to ModelPage as copy={copy}
[ ] Share card rendered (`npm run og`) and public/og/<route>.jpg committed
[ ] ModelCard rows created if used; task is a ModelTask choice, not a pipeline
[ ] Vitest contract asserted, including which controls re-derive and which re-run
[ ] @slow spec asserts a property of the real output, never a count
[ ] Roadmap status table and module page updated; plan issue closed once done on develop
```

---

## Reference

- **Roadmaps**: [`audio.md`](../roadmaps/audio.md) (the reference for the shared plumbing),
  [`vision.md`](../roadmaps/vision.md), [`nlp.md`](../roadmaps/nlp.md),
  [`multimodal.md`](../roadmaps/multimodal.md), [`graph.md`](../roadmaps/graph.md),
  [`tabular.md`](../roadmaps/tabular.md), [`rl.md`](../roadmaps/rl.md).
- **Transformers.js** (`@huggingface/transformers`): pipelines, WebGPU and WASM backends,
  `AutoProcessor`, `RawImage`.
- **onnxruntime-web**: direct ONNX inference. Import `onnxruntime-web/webgpu`.
- **ONNX weight mirrors**: `onnx-community/*` and `Xenova/*` mirror most published checkpoints.
  Neither is complete or authoritative, so verify.
