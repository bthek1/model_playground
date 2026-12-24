# WebGPU runtime (`src/webgpu/`)

The rules for the hand-written WGSL runtime. The concepts, module map and browser support are in
[`webgpu-inference.md`](../explanations/webgpu-inference.md). To add a model, write the kernel and register
a `ModelCard`: see [`adding-a-model.md`](../guides/adding-a-model.md).

- **Raw WebGPU only, no ML framework** *in `src/webgpu/`*. Pretrained models use **Transformers.js / ONNX
  Runtime Web** in their own modules ([`adding-a-model.md`](../guides/adding-a-model.md) §8).
- Kernels are WGSL files in `webgpu/shaders/`, imported as strings through Vite `?raw`. Types come from
  `@webgpu/types` (`types` in `tsconfig.app.json`).
- **Follow the pipeline in `runtime.ts` (`runMatmul`):** `getGPUDevice()` → `createComputePipeline(wgsl)` →
  buffers (`buffers.ts`) → `dispatchWorkgroups` → `readBackFloat32`.
- **Run heavy compute in the Web Worker** (`worker.ts`, through `workerClient.ts`). Never block the UI
  thread.
- **Cross-check every new kernel against a CPU reference**, in `e2e/specs/webgpu/`.
- **Free a buffer with `releaseBuffer()`, not `.destroy()`**, or the system panel's byte ledger drifts
  ([telemetry-panel.md](../explanations/telemetry-panel.md) §5).
- `detectWebGPU()` never throws. It returns `unsupported` / `no-adapter` / `no-device` / `ready`, and
  `ready` means a `GPUDevice` was acquired, not only that an adapter exists. The UI must degrade.
- **A false `unsupported` is common.** `navigator.gpu` needs a **secure context** (HTTPS or `localhost`),
  and **Firefox on Linux/macOS** needs `dom.webgpu.enabled` in `about:config`.
