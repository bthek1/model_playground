# In-Browser Inference with Raw WebGPU

This page covers `src/webgpu/`, the runtime that uses the WebGPU API directly. Models are WGSL compute
shaders, with no Transformers.js, ONNX Runtime or WebLLM. The rules are in
[`../modules/webgpu.md`](../modules/webgpu.md). To add a model see
[`../guides/adding-a-model.md`](../guides/adding-a-model.md).

> **Scope.** "No framework" applies to *this* module. Pretrained checkpoints run in `src/audio/`,
> `src/vision/`, `src/multimodal/` and `src/text/`, on Transformers.js, or on `onnxruntime-web` directly
> for `audio/enhance/` and `audio/vad/`. They also target WebGPU, through ONNX Runtime's providers. See
> [`architecture.md`](architecture.md#frontend-structure) and
> [`../guides/adding-a-model.md`](../guides/adding-a-model.md) §8–§9.

## Why raw WebGPU

- **Control.** Every kernel, buffer and dispatch is ours.
- **Bundle size.** No multi-megabyte runtime ships to the client.
- **Learning surface.** The playground is a place to understand GPU compute from the metal up.

The cost is that you write kernels yourself. Start from the kernels in `src/webgpu/shaders/`.

## The module map (`frontend/src/webgpu/`)

| File | Responsibility |
|------|----------------|
| `capabilities.ts` | `detectWebGPU()`: probes adapter, features and limits. Never throws. |
| `device.ts` | `getGPUDevice()`: memoised `GPUDevice`. Re-acquires after device-lost. |
| `buffers.ts` | Creates storage/uniform buffers, uploads data, reads results back. |
| `allocations.ts`, `timing.ts` | The GPU byte ledger (`trackBuffer`/`releaseBuffer`) and WGSL pass timing, for the [system panel](telemetry-panel.md). |
| `pipeline.ts` | Compiles a WGSL string into a `GPUComputePipeline`. |
| `pointRenderer.ts` | `PointRenderer`: the one **render** pipeline. Draws `/image-to-3d`'s point cloud. Returns `null` when there is no device. |
| `runtime.ts` | `runMatmul()`: the reference end-to-end kernel and benchmark. |
| `tensorops.ts` | `runTensorOp()`: add/sub/mul/div/matmul/transpose/scale, for the Tensor Arithmetic page. |
| `linearModel.ts` | `LinearTrainer`: mini-batch SGD for a softmax classifier, over an injected `MatmulFn` (GPU in the worker, CPU in tests). Backs the Training page. |
| `gnn.ts` | `GnnTrainer`: an L-layer graph neural network and its backward pass, over injected `matmul` and `Propagator` ops. One **encoder** for all three graph pages. `backward()` is node classification's softmax head. `backwardFrom(dOut, loss)` takes the other two heads' gradients. |
| `gat.ts` | `AttentionPropagator`: GAT's per-edge attention. It is **not** a scaled gather and does not use the aggregation shader. |
| `gnnRuntime.ts` | `GraphAggregator`: the aggregation kernel's buffers and dispatch. The graph is uploaded **once** per training run. |
| `graphSession.ts` | Worker-side owner of Cora, its layout and a streaming training run. The 15.5 MB feature matrix never crosses `postMessage`. |
| `linkPredictor.ts` | The **link-prediction head**: `score(u,v) = z_u · z_v`, BCE from the logit, a gradient into *both* endpoints, and `auc`/`averagePrecision`. |
| `linkSession.ts` | Worker-side owner of `/link-prediction`'s graph (Cora with held-out citations **removed**, `lib/edgeSplit.ts`), its layout and `topCandidates`. The final embeddings *do* cross `postMessage`, so a clicked pair is scored locally. |
| `graphPool.ts` | The **graph-classification head**: a sum/mean readout over each graph's nodes, and its adjoint. No parameters. |
| `proteinSession.ts` | Worker-side owner of PROTEINS: 1113 graphs, fetched or read from IndexedDB, joined into **one disjoint-union CSR**. Lays graphs out one at a time for the gallery. |
| `shaders/*.wgsl` | The kernels, imported as strings through Vite `?raw`. |
| `worker.ts` | Web Worker that owns the device and runs jobs off the main thread. |
| `workerClient.ts` | Main-thread promise API over the worker. |

**The aggregation kernel is the second shape of compute here.** `matmul.wgsl` is dense arithmetic.
`gnn_aggregate.wgsl` is a **scaled gather over a compressed-sparse-row (CSR) graph**: one invocation per
node, each walking its own neighbour slice. Cora as a dense adjacency matrix is 29 MB of mostly zeros,
against ~40 KB as CSR. All three graph pages dispatch this shader. They differ in the graph they upload
and the head on top. Its silent invariants are in [`../modules/graph.md`](../modules/graph.md).

**The Training page** draws the model as a schematic (`components/training/ModelArchitecture.tsx`):
`INPUT (784) ─► z=W·x+b ─► softmax ─► 10 probs`, 7,850 parameters. `ModelWeights.tsx` draws each class's
weights as a 28×28 image (red = for the digit, blue = against). It only reads the weight stream and
never touches the trainer. MNIST is cached in IndexedDB (`lib/mnistCache.ts`).

## The compute pipeline

Every kernel follows the same six steps. `runtime.ts::runMatmul` is the reference.

1. **Acquire the device.** `getGPUDevice()` requests it once and caches the promise. If the device is
   lost, the cache clears and the next call re-acquires.
2. **Compile the shader.** `createComputePipeline(device, wgsl)` uses `layout: "auto"`, which derives the
   bind-group layouts from the WGSL.
3. **Upload inputs.** `createStorageBuffer` writes `Float32Array`s into `STORAGE | COPY_DST` buffers.
   `createUniformBuffer` carries small params such as matrix dimensions.
4. **Bind.** A bind group maps buffers to the shader's `@binding(n)` slots.
5. **Dispatch.** `dispatchWorkgroups(x, y, z)` launches `ceil(dimension / workgroup_size)` groups per
   axis. The shader guards against out-of-range invocations.
6. **Read back.** `readBackFloat32` copies the output into a `MAP_READ` staging buffer and returns a
   detached `Float32Array`.

## Threading model

Heavy compute runs in a **dedicated Web Worker** (`worker.ts`) that owns its own `GPUDevice`:

```
main thread                          worker
  workerClient.call({type,id})  ──►  onmessage → runtime fn
  (input buffers transferred)        (result buffer transferred back)
  Promise resolves              ◄──  postMessage({id, ok, result})
```

`ArrayBuffer`s are **transferred**, not copied. `workerClient.ts` matches responses to requests by an
incrementing `id`.

> `navigator.gpu` is undefined in Node and happy-dom. `detectWebGPU()` returns `status: "unsupported"`
> there and does not throw.

## Browser support & requirements

`detectWebGPU()` reports one of four statuses, and the GPU Capabilities panel explains each one:

| Status | Meaning | Typical cause / fix |
|--------|---------|---------------------|
| `ready` | A `GPUDevice` was actually acquired, so compute will run. | n/a |
| `no-device` | Adapter exists but `requestDevice()` failed. | Driver blocked/out of resources. |
| `no-adapter` | `navigator.gpu` exists but offered no adapter. | No compatible GPU/driver in the environment. |
| `unsupported` | `navigator.gpu` is absent entirely. | See the two causes below. |

Two things commonly give a false `unsupported` on a capable machine:

- **A secure context is required.** Browsers expose `navigator.gpu` only on HTTPS or
  `http://localhost`/`127.0.0.1`. A plain-HTTP LAN origin (`http://192.168.x.x:5180`) hides it. So the
  Vite dev server runs over HTTPS (`@vitejs/plugin-basic-ssl`, see
  [`local-setup.md`](../guides/local-setup.md)). The panel detects `window.isSecureContext === false`.
- **Firefox on Linux/macOS needs a flag.** Set `dom.webgpu.enabled` to `true` in `about:config` and
  restart (still needed in Firefox 152). The panel tells Firefox users. Firefox also blanks
  `adapter.info.vendor`/`architecture` against fingerprinting, so "unknown" there is expected.

Baseline targets: Chrome/Edge 113+, Firefox 141+ (Windows) / flag on Linux+macOS, Safari 26+.

## Benchmarking

`runMatmul` times encode → submit → `onSubmittedWorkDone()` → readback and reports
`gflops = 2·M·K·N / seconds`. The "Compute Benchmark" card on `/home` runs a 512×512 matmul and checks one
output entry against a CPU reference, to catch a broken kernel or driver.

## Two runtimes on one page

`/image-to-3d` is the only route where both runtimes appear. The separation is between **modules, not
pages**:

- **Inference** is `src/vision/`: Depth Anything V2 through the generic vision worker, as on `/depth`.
- **Geometry** is `src/vision/pointCloud.ts`: pure arithmetic from a depth map to an interleaved
  `Float32Array` of `[x, y, z, r, g, b]`.
- **Rendering** is `src/webgpu/`: `pointRenderer.ts` plus `shaders/points.wgsl`.

They meet in the route as a plain buffer, and neither module imports the other. Three render rules:

- **Use instanced quads, not `point-list`.** WebGPU's point primitive is always one pixel, which reads as
  faint noise on a high-DPI screen. Each point is a two-triangle quad, offset in clip space and scaled by
  `w` so its screen size stays constant.
- **Depth testing is required.** Without it, points draw in buffer order and the back of the scene paints
  over the front, which looks like fog.
- **Write the vertex buffer once per result and the uniform once per frame.** The cloud is megabytes and
  the camera is 48 bytes. Re-uploading the cloud on each orbit tick stutters.

`PointRenderer.create()` returns `null` without a device, so the route shows the depth map and an
explanation instead of an empty canvas.

## Precision & limits

- Buffers are `f32`. `shader-f16` (when listed in `capabilities.features`) halves memory. Opt in per
  kernel.
- `maxStorageBufferBindingSize` and `maxBufferSize` bound the largest tensor. Large models must tile their
  weights across dispatches.

## Related

- The model catalogue API: [`../standards/api-contracts.md`](../standards/api-contracts.md)
- System architecture: [`architecture.md`](architecture.md)
- The other runtime: [`../roadmaps/audio.md`](../roadmaps/audio.md) and
  [`../roadmaps/vision.md`](../roadmaps/vision.md) (§3.15 for the point-cloud route)
