# In-Browser Inference with Raw WebGPU

This project runs models **on the user's GPU, inside the browser**. This document
covers the `src/webgpu/` runtime, which uses the WebGPU API directly — no
Transformers.js, ONNX Runtime, or WebLLM — with models expressed as WGSL compute
shaders. To add one see [`../guides/adding-a-model.md`](../guides/adding-a-model.md).

> **Scope.** That "no framework" rule is about *this* module. Running pretrained
> checkpoints is a separate concern living in `src/audio/` and `src/vision/`, on
> Transformers.js — or, for speech enhancement (`audio/enhance/`) and voice
> activity detection (`audio/vad/`), on `onnxruntime-web` directly. Those also
> target WebGPU (falling back to WASM), but through ONNX Runtime's providers
> rather than the pipeline below. See
> [`architecture.md`](architecture.md#frontend-structure) and
> [`../guides/adding-a-model.md`](../guides/adding-a-model.md) §8–§9. The two
> runtimes never mix inside a module — see **Two runtimes on one page** below for
> the single route where they appear together.

## Why raw WebGPU

- **Control.** Every kernel, buffer, and dispatch is ours — no framework
  abstractions between the code and the device.
- **Bundle size.** No multi-megabyte runtime shipped to the client.
- **Learning surface.** The playground is a place to understand GPU compute from
  the metal up.

The trade-off: you write kernels yourself. Start from the reference kernels in
`src/webgpu/shaders/` and specialise.

## The module map (`frontend/src/webgpu/`)

| File | Responsibility |
|------|----------------|
| `capabilities.ts` | `detectWebGPU()` — probe adapter, features, limits. Never throws. |
| `device.ts` | `getGPUDevice()` — memoised `GPUDevice`; re-acquires after device-lost. |
| `buffers.ts` | Create storage/uniform buffers, upload data, read results back. |
| `pipeline.ts` | Compile a WGSL string into a `GPUComputePipeline`. |
| `pointRenderer.ts` | `PointRenderer` — the one **render** pipeline here (every other is compute): draws `/image-to-3d`'s point cloud. Returns `null` rather than throwing when there is no device. |
| `runtime.ts` | `runMatmul()` — the reference end-to-end kernel + benchmark. |
| `tensorops.ts` | `runTensorOp()` — dispatch table for basic matrix arithmetic (add/sub/mul/div/matmul/transpose/scale), backing the Tensor Arithmetic page. |
| `linearModel.ts` | `LinearTrainer` — mini-batch SGD training of a softmax classifier; the heavy matmuls use an injected `MatmulFn` (GPU in the worker, CPU in tests). Backs the Training page. |
| `gnn.ts` | `GnnTrainer` — an L-layer graph neural network and its backward pass, over injected `matmul` and `Propagator` ops (GPU in the worker, CPU reference in tests). One **encoder** for all three graph pages: `backward()` is node classification's softmax head, and `backwardFrom(dOut, loss)` is the seam the other two heads push their own gradient through. |
| `gat.ts` | `AttentionPropagator` — GAT's per-edge attention. The one architecture that is **not** a scaled gather, and the one that does not use the aggregation shader. |
| `gnnRuntime.ts` | `GraphAggregator` — the aggregation kernel's device buffers and dispatch. The graph is uploaded **once** and left on the device for the whole training run. |
| `graphSession.ts` | Worker-side owner of the Cora dataset, its layout and a streaming training run. Neither the 15.5 MB feature matrix nor the layout ever crosses `postMessage`. |
| `linkPredictor.ts` | The **link-prediction head**: `score(u,v) = z_u · z_v`, BCE computed from the logit, its gradient scattered into *both* endpoints, and `auc`/`averagePrecision`. Backs `/link-prediction`. |
| `linkSession.ts` | Worker-side owner of `/link-prediction`'s graph — Cora with 15 % of its citations **removed** (`lib/edgeSplit.ts`) — its training-graph layout, and `topCandidates`. Unlike the feature matrix, the final embeddings *do* cross `postMessage`, so a clicked pair is scored locally. |
| `graphPool.ts` | The **graph-classification head**: a sum/mean readout over each graph's nodes and its adjoint. No parameters — pooling and a linear layer commute, so the logits are pooled directly. Backs `/graph-classification`. |
| `proteinSession.ts` | Worker-side owner of PROTEINS: 1113 graphs fetched (or read from IndexedDB) and joined into **one disjoint-union CSR**, so the same kernel trains them full-batch. Lays graphs out one at a time, on request, for the gallery. |
| `shaders/*.wgsl` | The compute kernels (imported as strings via Vite `?raw`). |
| `worker.ts` | Web Worker that owns the device and runs jobs off the main thread. |
| `workerClient.ts` | Main-thread promise API over the worker (request correlation). |

> **The aggregation kernel is the second shape of compute here.** `matmul.wgsl` is
> dense arithmetic over contiguous rows; `gnn_aggregate.wgsl` is a **scaled gather
> over a compressed-sparse-row graph** — one invocation per node, each walking its
> own neighbour slice — which is what message passing is. It carries three
> invariants that fail silently rather than loudly: the self-loop is *not* stored
> and is added by the kernel (`A_hat = A + I`), the graph must be symmetric because
> that is what makes the backward pass's transpose the same dispatch with the two
> scale vectors swapped, and the projection must happen before the gather. CSR and
> not a dense adjacency matrix: Cora dense is 29 MB of mostly zeros against ~40 KB.
> See [`../roadmaps/graph.md`](../roadmaps/graph.md).
>
> **Three pages, one kernel, three heads.** `/graph`, `/link-prediction` and
> `/graph-classification` all dispatch this same shader over one uploaded CSR.
> What differs is the graph handed to it — the full Cora, Cora with its held-out
> citations removed, and the disjoint union of 1113 proteins — and the head on top.
> Each of those two differences is where its page's correctness lives, and both
> fail without an error: a held-out edge left in the CSR makes link-prediction AUC go
> *up*, and an edge leaking across two graphs in a union trains perfectly happily.

> **Training-page visualization.** The Training route is a full-bleed **stage**
> whose background *is* the model's architecture schematic
> (`components/training/ModelArchitecture.tsx`): `INPUT (784) ─► z=W·x+b ─►
> softmax ─► 10 probs`, the 7,850-parameter budget, and each output class drawn as
> a real 28×28 input grid and every parameter: the 10 per-class weight templates
> (`ModelWeights.tsx`, each a 28×28 image of all 784 weights, red = for the digit /
> blue = against, plus the bias), which sharpen into digit shapes as training runs.
> The schematic sits on a pan/zoom canvas (`components/viz/PanZoom.tsx`) —
> drag to pan, wheel to scroll, ⌘/Ctrl-wheel or the buttons to zoom, double-click
> to fit. Dataset and hyperparameter forms live in `dialog`/`popover` overlays; the
> loss/accuracy charts are a collapsible HUD popover. The sidebar and navbar
> (`AppLayout`) are unchanged. The decoded MNIST pool is cached in IndexedDB
> (`lib/mnistCache.ts`) so it survives page reloads. This is presentation only — it
> reads the same weight stream and never touches the trainer or the GPU compute path.

## The compute pipeline

Every kernel follows the same six steps (see `runtime.ts::runMatmul` for the
canonical implementation):

1. **Acquire the device** — `getGPUDevice()` requests an adapter and device once
   and caches the promise. If the device is lost (driver reset, tab
   backgrounded), the cache clears so the next call re-acquires.
2. **Compile the shader** — `createComputePipeline(device, wgsl)` builds a
   pipeline with `layout: "auto"`, deriving bind-group layouts from the WGSL.
3. **Upload inputs** — `createStorageBuffer` writes host `Float32Array`s into
   `STORAGE | COPY_DST` buffers; `createUniformBuffer` carries small params
   (e.g. matrix dimensions).
4. **Bind** — a bind group maps buffers to the `@binding(n)` slots the shader
   declares.
5. **Dispatch** — `dispatchWorkgroups(x, y, z)` launches a grid of workgroups.
   The grid size is `ceil(dimension / workgroup_size)` per axis; the shader
   guards against out-of-range invocations.
6. **Read back** — `readBackFloat32` copies the output buffer into a
   `MAP_READ` staging buffer and returns a detached `Float32Array`.

## Threading model

Heavy compute runs in a **dedicated Web Worker** (`worker.ts`) so the UI thread
never blocks. The worker owns its own `GPUDevice`. Communication:

```
main thread                          worker
  workerClient.call({type,id})  ──►  onmessage → runtime fn
  (input buffers transferred)        (result buffer transferred back)
  Promise resolves              ◄──  postMessage({id, ok, result})
```

Input/output `ArrayBuffer`s are **transferred**, not copied, so large tensors
move between threads with zero-copy. `workerClient.ts` correlates responses to
requests by an incrementing `id`.

> WebGPU is available in workers, but `navigator.gpu` is undefined in Node/test
> environments (happy-dom). `detectWebGPU()` returns `status: "unsupported"`
> there rather than throwing — the UI degrades gracefully.

## Browser support & requirements

`detectWebGPU()` reports one of four statuses, which the GPU Capabilities panel
turns into a plain-language message:

| Status | Meaning | Typical cause / fix |
|--------|---------|---------------------|
| `ready` | A `GPUDevice` was actually acquired — compute will run. | — |
| `no-device` | Adapter exists but `requestDevice()` failed. | Driver blocked/out of resources. |
| `no-adapter` | `navigator.gpu` exists but offered no adapter. | No compatible GPU/driver in the environment. |
| `unsupported` | `navigator.gpu` is absent entirely. | See the two gotchas below. |

Note that `ready` means a device was **acquired**, not merely that an adapter was
listed — `detectWebGPU()` calls `requestDevice()` (and discards the probe device)
so the panel never claims access it can't back up.

Two things commonly produce a false `unsupported` on a perfectly capable machine:

- **Secure context required.** Browsers only expose `navigator.gpu` on HTTPS or
  `http://localhost`/`127.0.0.1`. A plain-HTTP LAN origin (e.g.
  `http://192.168.x.x:5180`) hides the API. The Vite dev server therefore runs
  over HTTPS (`@vitejs/plugin-basic-ssl`) — see
  [`local-setup.md`](../guides/local-setup.md). The panel detects
  `window.isSecureContext === false` and says so.
- **Firefox on Linux/macOS needs a flag.** Firefox enabled WebGPU by default on
  Windows first; on Linux and macOS (even Firefox 152) it stays behind
  `dom.webgpu.enabled` in `about:config` — set it to `true` and restart. The
  panel special-cases Firefox and points users at the flag. (Firefox also blanks
  `adapter.info.vendor`/`architecture` for anti-fingerprinting, so those show as
  "unknown" — expected, not a bug.)

Baseline targets: Chrome/Edge 113+, Firefox 141+ (Windows) / flag on Linux+macOS,
Safari 26+.

## Benchmarking

`runMatmul` times encode → submit → `onSubmittedWorkDone()` → readback and
reports `gflops = 2·M·K·N / seconds`. The playground's "Compute Benchmark" card
runs a 512×512 matmul and cross-checks one output entry against a CPU reference
to catch a broken kernel or driver. This same number is what you'd `POST` to
`/api/registry/runs/` as run metadata.

## Two runtimes on one page

`/image-to-3d` is the only route where the hand-written WGSL runtime and the
Transformers.js runtime appear together, and it is worth being precise about how,
because "keep the runtimes separate" could otherwise read as "never on the same
page".

The rule is about **modules, not pages**:

- The inference half is `src/vision/` — Depth Anything V2 through the generic
  vision worker, exactly as `/depth` runs it. It knows nothing about rendering.
- The geometry is `src/vision/pointCloud.ts` — pure arithmetic, no GPU, no model.
  It turns a depth map into an interleaved `Float32Array` of `[x, y, z, r, g, b]`.
- The render half is `src/webgpu/` — `pointRenderer.ts` plus
  `shaders/points.wgsl`. It takes a `Float32Array` and never learns where it came
  from.

They meet in the route, as a plain buffer. Neither module imports the other, so
neither one's rules bend: `src/webgpu/` still contains no framework, and
`src/vision/` still contains no WGSL.

Three things this page settled about the render side specifically:

- **Instanced quads, not `point-list`.** WebGPU's point primitive is always one
  pixel — there is no `gl_PointSize` — so a few hundred thousand points on a
  high-DPI backing store read as faint noise. Each point is an instance of a
  two-triangle quad, offset in clip space and scaled by `w` so it stays a
  constant size on screen.
- **Depth testing is required, not an optimisation.** Without a depth attachment
  the points draw in buffer order and the back of the scene paints over the
  front, which looks like fog rather than geometry.
- **Write the vertex buffer once per result, the uniform once per frame.** The
  cloud is megabytes; the camera is 48 bytes. Re-uploading the cloud on every
  orbit tick is the difference between tracking the pointer and stuttering.

And one about degrading: `PointRenderer.create()` returns `null` where
`detectWebGPU()` would return a non-`ready` status, so the route renders the depth
map and an explanation instead of an empty canvas. A 3-D view that takes the page
down on a machine without a GPU is worse than one that says so.

## Precision & limits

- Buffers here are `f32`. `shader-f16` (when advertised in `capabilities.features`)
  halves memory and can speed up compute — opt in per kernel.
- `maxStorageBufferBindingSize` and `maxBufferSize` (shown in the capabilities
  panel) bound the largest tensor a device will accept. Large models must tile
  their weights across multiple dispatches.

## Related

- API for the catalog / run metadata: [`../standards/api-contracts.md`](../standards/api-contracts.md)
- System architecture: [`architecture.md`](architecture.md)
- The other in-browser runtime, task by task: [`../roadmaps/audio.md`](../roadmaps/audio.md)
  and [`../roadmaps/vision.md`](../roadmaps/vision.md) (§3.15 for the point-cloud route)
- Roadmaps for categories not yet built: the [`roadmap`-labelled issues](https://github.com/bthek1/model_playground/issues?q=is%3Aissue+label%3Aroadmap)
