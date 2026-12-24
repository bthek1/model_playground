# Architecture

## Overview

**Model Playground** runs machine-learning models in the browser, on the user's own GPU or CPU. It is a
decoupled monorepo: a Django REST Framework backend and a React SPA that talk over HTTP. They share no
code. The [API contract](../standards/api-contracts.md) is their only interface.

![The React app runs models in Web Workers on the user's hardware. Django stores only the catalogue. Weights come from a CDN.](../diagrams/system-overview.svg)

- The backend is a **model registry**. It stores the catalogue and the run metrics that clients report.
  It never runs inference.
- The browser fetches weights from a model host (`ModelCard.weights_url` or the Hugging Face CDN), never
  through Django.
- The frontend also ships alone, as a static site with `VITE_BACKEND=off`. See
  [`deployment.md`](../guides/deployment.md) §10.

## Backend Structure

```
backend/
├── core/                  settings/ (base, dev, prod, test), urls.py, celery.py, wsgi.py, asgi.py
├── apps/
│   ├── accounts/          CustomUser (UUID key, email sign-in), registration, profile
│   ├── pages/             /api/health/ and the example Celery task endpoints
│   └── registry/          ModelCard (catalogue entry) and InferenceRun (run record)
├── tests/                 Tests that span apps, such as the env file layout
├── manage.py
└── pyproject.toml         Dependencies (uv), pytest and ruff config
```

| Decision | Reason |
|---|---|
| One app per domain. Cross-domain calls go through services | Each app stays replaceable |
| Business logic in `services.py`, not in views | Views stay thin and logic is testable alone |
| Split settings chosen by `DJANGO_SETTINGS_MODULE` | An environment file overrides only what differs |
| UUID primary keys | The API does not expose sequential ids |
| A registry, not an inference server | The backend stays cheap, whatever the model traffic |

Conventions: [`backend.md`](../standards/backend.md).

## Frontend Structure

```
frontend/
├── src/
│   ├── api/               Axios client, endpoint functions, query keys
│   ├── routes/            File-based routes, one per page
│   ├── components/
│   │   ├── model/         The task page shell: ModelPage, ModelPicker, ModelStatus, panels
│   │   ├── viz/           Schematic, heatmap, PanZoom and readout primitives
│   │   ├── charts/        The lazy ECharts wrapper
│   │   └── ui/            Generated shadcn/ui components
│   ├── model/             Shared by every modality: useModelWorker, useTaskSlots, backend probe,
│   │                      size guardrail, progress, weight cache, licences
│   ├── webgpu/            Hand-written WGSL runtime: device, buffers, pipeline, worker, shaders/
│   ├── audio/             Pretrained audio models (enhance/ and vad/ use ONNX Runtime directly)
│   ├── vision/            Pretrained vision models (zeroshot/, sam/ and pose/ own their engines)
│   ├── multimodal/        Vision-language models: one streaming engine, three routes
│   ├── text/              Pretrained NLP models (qa/ and text generation own their engines)
│   ├── tabular/           Models fitted in the tab on the user's CSV
│   ├── forecast/          Forecasting baselines and a rolling backtest (no worker)
│   ├── rl/                Reinforcement learning, trained on the CPU
│   ├── theory/            Graph walks and BFS (no worker)
│   ├── telemetry/         Samplers for the system panel
│   ├── analytics/         Anonymous product analytics (off without a build key)
│   ├── legal/             Data behind the privacy, terms and licence pages
│   ├── seo/               Titles, copy and head tags, shared with the build
│   ├── notes/             Short write-ups, one chunk each
│   ├── hooks/ lib/ schemas/ store/ types/
│   ├── test/              Vitest setup, MSW handlers, the task page harness
│   └── __tests__/         Route tests and conventions.test.ts
├── e2e/                   Playwright fixtures, page objects and specs
└── vite.config.ts
```

Conventions: [`frontend.md`](../standards/frontend.md). Rules for each module:
[`docs/modules/`](../modules/).

### Every task page is one pipeline

SELECT, LOAD, RUN, OUTPUT. Two state machines sit behind it: *load*, one per worker, and *run*, one per
request. Every task hook returns the same contract, so a new page fills four slots and designs no
layout. Nothing downloads until the user asks. See
[`model-page-pattern.md`](../standards/model-page-pattern.md).

### Two client-side runtimes, kept apart

| Runtime | Where | Used by |
|---|---|---|
| Hand-written WGSL | `src/webgpu/` | Tensor arithmetic, linear and MNIST training, graph neural networks, the tabular matmuls, benchmarks, the point-cloud renderer |
| Transformers.js pipelines | `src/audio/`, `src/vision/`, `src/text/` | Most pretrained tasks |
| Transformers.js model classes | `src/multimodal/`, `vision/zeroshot/`, `vision/sam/`, `text/qa/` | Tasks a pipeline cannot carry |
| `kokoro-js` | `src/audio/` | Kokoro text to speech |
| `onnxruntime-web` directly | `audio/enhance/`, `audio/vad/` | Models with no Transformers.js task (DeepFilterNet3, Silero VAD) |

`src/webgpu/` uses no ML framework, and neither side imports the other. `/image-to-3d` is the one page
that uses both. They meet in the route as a plain `Float32Array`.

A task gets its own engine only when a plain `pipeline()` call fails it. The cases are in
[`adding-a-model.md`](../guides/adding-a-model.md) §10. An engine is always three files: a pure
`engine.ts`, a thin `*.worker.ts` that alone imports the runtime, and a `client.ts` that lets the hook be
tested without a real worker.

### Work around the model lives in pure modules

Tiling, unprojection, compositing, character offsets, edge splits and graph unions import no runtime,
worker or canvas. They all fail by producing a **plausible result** instead of an error, so an exact
test of the arithmetic is the only thing that catches a bug. Examples: `vision/tile.ts`,
`vision/pointCloud.ts`, `vision/matte.ts`, `text/offsets.ts`, `lib/edgeSplit.ts`, `lib/proteins.ts`.

### Tests come in three layers

pytest covers the backend. Vitest with MSW covers frontend units and components in `happy-dom`.
Playwright covers what needs a real browser: routing, auth, layout and WebGPU. See
[`e2e-testing.md`](../guides/e2e-testing.md).

## Data Flow

**Inference with a WGSL kernel**

1. The page calls `workerClient.ts`, which posts the input buffers to the Web Worker.
2. The worker (`worker.ts`, `runtime.ts`) gets the GPU device, compiles the WGSL and uploads the buffers.
3. It dispatches the kernel, reads the output back, and transfers it to the page.

The pipeline is explained in [`webgpu-inference.md`](webgpu-inference.md).

**An API request**

1. A component calls a hook, and TanStack Query calls a function in `src/api/`.
2. The Axios client adds the JWT and sends the request. See [`auth-flow.md`](auth-flow.md).
3. A DRF view calls a service, which uses the ORM.
4. The response fills the query cache, and React renders again.

## Environment Configuration

Development uses **one `.env` in the project root** (#61). Django reads `../.env`, Vite reads it through
`envDir`, and `docker-compose.yml` passes it to every service. Production uses `.env.prod`, passed with
`--env-file`. Neither is committed. [`.env.example`](../../.env.example) and
[`.env.prod.example`](../../.env.prod.example) list and explain every variable. Only `VITE_*` keys reach
the bundle, and `envExposure.test.ts` proves it.
