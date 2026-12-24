# Architecture

## Overview

**Model Playground** runs machine-learning models — LLMs, computer vision, and
custom networks — **directly in the browser on the user's GPU or CPU**.
Inference never touches the server: weights are fetched to the client and all
compute happens on the local device, in hand-written WGSL shaders or through
Transformers.js / ONNX Runtime Web. Because the machine doing
the work is the user's, a hideable **system panel** reports what that work costs
— see `docs/explanations/telemetry-panel.md`, which is also where the limits of
what a browser can measure are written down.

It is a **decoupled monorepo**: a Django REST Framework backend and a React SPA
frontend, developed and deployed independently, communicating over HTTP.

```
┌────────────────────────────────────────────────────────────────────┐
│                           Monorepo root                            │
│                                                                    │
│  ┌───────────────────────────┐   HTTP/JSON   ┌──────────────────┐ │
│  │   frontend/  React SPA     │ ───────────► │  backend/  DRF   │ │
│  │                            │ ◄─────────── │  model registry  │ │
│  │  ┌──────────────────────┐  │  catalog +    └────────┬─────────┘ │
│  │  │  WebGPU runtime      │  │  run metadata          │           │
│  │  │  (device → pipeline  │  │               ┌────────▼────────┐  │
│  │  │   → dispatch), in a  │  │               │   PostgreSQL    │  │
│  │  │  Web Worker          │  │               └─────────────────┘  │
│  │  └──────────┬───────────┘  │                                    │
│  └─────────────┼──────────────┘                                    │
│         ┌──────▼───────┐  weights fetched from a model host / CDN  │
│         │  User's GPU  │  (not the Django backend)                 │
│         └──────────────┘                                           │
└────────────────────────────────────────────────────────────────────┘
```

The backend is a **model registry**: it stores the catalog (metadata, weights
URLs, per-model config) and records inference-run metrics reported by the
client. It does **not** run inference. The two applications **share no code**;
the API contract (`docs/standards/api-contracts.md`) is the only interface
between them. How in-browser inference works is covered in
`docs/explanations/webgpu-inference.md`.

---

## Backend Structure

```
backend/
├── core/                  Django project package
│   ├── settings/
│   │   ├── base.py        Shared settings for all environments
│   │   ├── dev.py         Development overrides (SQLite fallback, DEBUG=True)
│   │   ├── prod.py        Production overrides
│   │   └── test.py        Test runner settings
│   ├── urls.py            Root URL configuration
│   ├── wsgi.py
│   └── asgi.py
├── apps/                  All domain applications
│   ├── accounts/          User model, registration, profile
│   │   ├── models.py      CustomUser (UUID PK, extends AbstractUser)
│   │   ├── serializers.py Request/response shapes
│   │   ├── services.py    Business logic (user creation, etc.)
│   │   ├── views.py       Class-based API views
│   │   └── urls.py
│   ├── pages/             Infrastructure endpoints
│   │   └── views.py       /api/health/ liveness check
│   └── registry/          Model catalog + inference-run metadata
│       ├── models.py      ModelCard (catalog entry), InferenceRun (run record)
│       ├── serializers.py Catalog / run request-response shapes
│       ├── services.py    record_inference_run()
│       ├── views.py       ModelCardViewSet, InferenceRunViewSet (DRF router)
│       └── urls.py        /api/registry/…
├── manage.py
├── pyproject.toml         Python dependencies (managed by uv)
└── .envrc                 direnv: venv + sources the root ../.env
```

### Key design decisions

**One app per domain.** Each `apps/<name>/` package owns a single bounded domain. Cross-domain dependencies go through service functions, not direct model imports from another app.

**Business logic in `services.py`.** Views delegate to service functions — they never contain business rules. This keeps views thin and services testable in isolation.

**Split settings.** `base.py` contains all environment-agnostic config. Each environment file imports from `base` and overrides only what it needs. The active settings module is selected via `DJANGO_SETTINGS_MODULE`.

**UUID primary keys.** All models use `UUIDField(default=uuid4)` as the primary key to avoid exposing sequential integer IDs in the API.

**Registry, not inference server.** The `registry` app is deliberately thin: it
serves catalog metadata and stores client-reported run metrics. Weights live on
a model host/CDN (`ModelCard.weights_url`); GPU compute happens in the browser.
This keeps the backend cheap and stateless with respect to ML workloads.

---

## Frontend Structure

```
frontend/
├── src/
│   ├── api/
│   │   ├── client.ts      Axios instance — base URL, JWT interceptor
│   │   ├── auth.ts        Auth API call functions
│   │   ├── models.ts      Registry API (list/get models, record runs)
│   │   └── queryKeys.ts   Centralised TanStack Query key constants
│   ├── components/        Shared / reusable UI components
│   │   ├── model/         The task-page shell: ModelPage, ModelPicker, ModelStatus,
│   │   │                    InputPanel, OutputPanel, RunButton, ScoreList
│   │   ├── viz/           Model-visualization primitives (schematic, heatmap, PanZoom, readout)
│   │   └── ui/            shadcn/ui copy-paste components (Button, Input, Form, Card…)
│   ├── webgpu/            Raw-WebGPU runtime (no ML framework — see below)
│   │   ├── capabilities.ts  detectWebGPU() — adapter/features/limits probe
│   │   ├── device.ts        Shared GPUDevice (memoised, device-lost aware)
│   │   ├── buffers.ts       Storage/uniform buffer + readback helpers
│   │   ├── pipeline.ts      WGSL → GPUComputePipeline
│   │   ├── runtime.ts       runMatmul() reference kernel + benchmark
│   │   ├── allocations.ts   Per-realm GPU byte ledger (no API reports VRAM)
│   │   ├── timing.ts        timestamp-query compute-pass timing (optional feature)
│   │   ├── worker.ts        Web Worker that owns the device, runs jobs
│   │   ├── workerClient.ts  Main-thread promise API over the worker
│   │   └── shaders/         WGSL compute shaders (matmul, elementwise, scale, transpose)
│   ├── audio/             Pretrained audio models (Transformers.js; enhance/ + vad/ bare ONNX)
│   ├── vision/            Pretrained vision models
│   │   ├── image.ts         Decode / capture / downscale + the worker image payload
│   │   ├── draw.ts          Canvas overlays: boxes, sequential heatmap, class masks
│   │   ├── engine.ts        Pure message handler (one model live, warm-up, dispose)
│   │   ├── vision.worker.ts Thin worker wrapper + the Transformers.js factory
│   │   └── classification.ts, samples.ts, types.ts, client.ts
│   ├── multimodal/        Vision-language models: one streaming engine, three routes
│   │   ├── engine.ts        AutoModelForImageTextToText + AutoProcessor (no pipeline)
│   │   ├── prompt.ts        The composed prompt, shown before the click
│   │   └── frames.ts        N frames sampled by count, not by rate
│   ├── text/              Pretrained NLP models (a string needs no decode step)
│   │   ├── engine.ts        The generic pipeline worker's pure message handler
│   │   ├── offsets.ts       The character offsets Transformers.js does not return
│   │   ├── highlight.ts, mask.ts, zeroShot.ts  Pure derivations over a result in hand
│   │   └── qa/              Its own engine: the span survives only if the tokens do
│   ├── tabular/           Models fitted in the tab on the user's CSV (no checkpoint)
│   ├── forecast/          Forecasting baselines + rolling backtest (no model, no worker)
│   ├── rl/                Reinforcement learning, trained in the tab on the CPU
│   │   ├── envs/            FrozenLake, CartPole (transcribed from Gymnasium), a toy reacher
│   │   ├── session.ts       Pure worker handler: pacing, ≤ 60 Hz posts, Stop between steps
│   │   ├── stepper.ts       The seam every learner plugs into, one env step at a time
│   │   ├── qLearning.ts, valueIteration.ts   Tabular learner + its exact reference
│   │   ├── policyGradient.ts, policyNet.ts   REINFORCE / Actor-Critic, backward by hand
│   │   └── behaviourCloning.ts, demos.ts     /robotics' cloning entry and its demonstrator
│   ├── model/             Shared across modalities: backend probe, size guardrail,
│   │                        worker lifecycle, aggregate progress, weight cache
│   │   ├── useModelWorker.ts   The two state machines every task hook wraps
│   │   ├── useTaskSlots.ts     Task hook → ModelPicker/ModelStatus props + the error split
│   │   └── catalogue.ts        CatalogueEntry (every entry type extends it) + useCatalogueEntry
│   ├── theory/            Discrete maths: graph walks and BFS (no model, no worker)
│   ├── analytics/         Anonymous product analytics (off without a build key)
│   ├── legal/             Data behind the privacy, terms and licence pages
│   ├── seo/               Per-page titles, copy and head tags, shared with the build
│   ├── notes/             Short write-ups, one chunk each
│   ├── telemetry/         The system panel's samplers, ring buffer and 1 Hz loop
│   │                        (load and capacity only — see telemetry-panel.md)
│   ├── hooks/             Custom hooks encapsulating business logic
│   │   ├── useAuth.ts     Auth state, login, logout
│   │   ├── useWebGPU.ts   WebGPU capability probe (for the UI)
│   │   ├── useGpuBenchmark.ts  Runs the matmul kernel via the worker
│   │   └── useModels.ts   Model catalog query
│   ├── lib/
│   │   ├── utils.ts       cn() helper (clsx + tailwind-merge)
│   │   └── date.ts        date-fns wrappers (formatDate, formatRelative)
│   ├── routes/            TanStack Router file-based routes
│   │   ├── __root.tsx     Root layout
│   │   ├── index.tsx      Home page
│   │   ├── login.tsx      Login page
│   │   └── playground.tsx GPU capabilities + benchmark + model catalog
│   ├── schemas/           Zod validation schemas (one file per domain)
│   │   └── auth.ts        Login and register schemas
│   ├── store/             Zustand global state (one file per concern)
│   │   ├── ui.ts          UI flags (sidebar, system panel, theme)
│   │   └── auth.ts        Client-side auth flags
│   ├── test/
│   │   ├── setup.ts       Vitest setup (imports @testing-library/jest-dom)
│   │   └── taskPage.tsx   Route-test harness: hook-state builders + the §8 contract suite
│   ├── __tests__/
│   │   ├── routes/        One test per route, each registering the §8 contract
│   │   └── conventions.test.ts  Fails if a route or hook drifts back to hand-wiring
│   ├── types/
│   │   └── auth.ts        TypeScript types matching API contracts
│   └── main.tsx           App entry point (QueryClient, RouterProvider)
├── vite.config.ts
└── package.json
```

### Key design decisions

**TanStack Router for routing.** Routes are file-based under `src/routes/`. The router generates a fully type-safe route tree. Route loaders prefetch data via the QueryClient before the component renders.

**TanStack Query for server state.** All data fetched from the API lives in the Query cache. Components never manage async loading/error state manually — they call `useQuery` or `useMutation`.

**Axios interceptor for JWT.** A single Axios instance in `client.ts` attaches `Authorization: Bearer <token>` headers and handles silent token refresh on 401 responses. No component ever touches tokens directly.

**No business logic in components.** Components render UI. All logic (auth checks, data transformation, API calls) lives in hooks under `src/hooks/`.

**Tailwind CSS v4 + shadcn/ui for styling.** All components use Tailwind utility classes. shadcn/ui components are copied into `src/components/ui/` via `npx shadcn@latest add <component>` and never modified directly. The `cn()` helper in `src/lib/utils.ts` (backed by `clsx` + `tailwind-merge`) handles conditional class merging.

**React Hook Form + Zod for forms.** Form schemas are defined in `src/schemas/` (one file per domain) using Zod. Components use `useForm` with `zodResolver`. shadcn/ui `Form`, `FormField`, `FormItem`, and `FormMessage` primitives wrap the RHF context.

**Zustand for global UI state.** Lightweight slices in `src/store/` (one file per concern) hold UI flags that don't belong in TanStack Query (e.g. sidebar open/close, logout-in-progress). The `immer` middleware is used for all mutations. Server-fetched data stays in TanStack Query — never in Zustand.

One slice persists: `store/models.ts` writes the selected model and the intent to load it to `localStorage`, which is what lets a task page come back where the user left it after a refresh (see [`../standards/model-page-pattern.md`](../standards/model-page-pattern.md) §5b). It goes through a `safeStorage` adapter that resolves `globalThis.localStorage` per call and swallows the private-mode throw — a preference is a convenience, never a reason for the page to fail.

**Vitest + React Testing Library for tests.** Tests run in a `happy-dom` environment configured in `vite.config.ts`. Test files are co-located with the source file they test (e.g. `useAuth.test.tsx` next to `useAuth.ts`).

**A three-layer test pyramid.** pytest covers the backend; Vitest + React Testing
Library + MSW cover frontend units and components in `happy-dom`; **Playwright**
(`frontend/e2e/`) covers real-browser end-to-end flows. The split is deliberate —
E2E is reserved for what happy-dom structurally cannot reach: TanStack Router
navigation and the app shell, JWT auth against a real browser (including the
silent 401 refresh), and **WebGPU**, which only exists in a real browser. GPU specs
are their own Playwright project and skip when no GPU device is available, so the
suite stays green on a GPU-less machine, while the graceful-degradation specs run
everywhere. See [`../guides/e2e-testing.md`](../guides/e2e-testing.md).

**Every task page is Select → Load → Run → Output.** The routes under `src/routes/` that
run a model — the audio, vision, vision-language and NLP routes, plus tensor
arithmetic and training —
share one four-stage pipeline: pick a model, load its weights, run it on an input, show
the result. Two orthogonal state machines back it: a *load* machine per worker
(`idle → loading → ready | error`) and a *run* machine of id-correlated requests. Task
hooks all return the same contract, so the worker plumbing lives once and a new task page
is four slots to fill rather than a page to design. `idle` is the default — nothing
downloads until the user consents to the size. See
[`../standards/model-page-pattern.md`](../standards/model-page-pattern.md).

**Raw WebGPU for inference — no ML framework, *in `src/webgpu/`*.** That module
talks to the WebGPU API directly: acquire a `GPUDevice`, compile WGSL into a
compute pipeline, upload inputs to storage buffers, dispatch, read results back.
Models are expressed as WGSL kernels for maximum control and a minimal bundle.
Heavy compute runs in a **Web Worker** (`worker.ts`) so the UI thread stays
responsive. See `docs/explanations/webgpu-inference.md` for the full pipeline and
`docs/guides/adding-a-model.md` to add a model.

**Two client-side runtimes, kept apart.** The rule above scopes to the
hand-written runtime. Running *pretrained* checkpoints is a separate concern with
its own dependencies, and lives in the per-modality folders `src/audio/`,
`src/vision/`, `src/multimodal/` and `src/text/`:

| Runtime | Where | Used by |
|---|---|---|
| Hand-written WGSL | `src/webgpu/` | tensor arithmetic, linear/MNIST training, **graph neural networks**, benchmarks |
| Transformers.js (`@huggingface/transformers`, `kokoro-js`) | `src/audio/` | ASR, audio classification, TTS |
| Transformers.js | `src/vision/` | thirteen of the twenty Computer Vision tasks — classification, depth, detection, segmentation, both zero-shot tasks, embeddings, SAM, pose, a frame-level video baseline, background removal, super-resolution and depth-to-point-cloud |
| Transformers.js (model classes, not a pipeline) | `src/multimodal/` | the three vision-language routes — image+text, VQA and video+text, over one engine |
| Transformers.js | `src/text/` | five of the eleven NLP tasks — classification, NER, extractive QA, zero-shot and fill-mask |
| `onnxruntime-web` **directly** | `src/audio/enhance/`, `src/audio/vad/` | speech enhancement (DeepFilterNet3), voice activity detection (Silero VAD) |

Inside `src/vision/` there is a second split, on a different axis. Ten routes are plain
`pipeline()` calls and share one generic worker; three own an engine, because the
pipeline abstraction fails them in different ways — it re-encodes work worth
keeping (`zeroshot/`), it hides a split worth exploiting (`sam/`), or the task is two
models at once (`pose/`). `src/text/qa/` is the same criterion one modality over: the
`question-answering` pipeline returns an answer string and **not** the character
offsets its own types declare, so the route drives the tokenizer and model directly to
keep the span. The criterion and the cases are in `docs/guides/adding-a-model.md` §10. An engine is always the same
three files — a pure `engine.ts`, a thin `*.worker.ts` that is the only importer of the
runtime, and a `client.ts` so the hook can be tested without `new Worker`.

**A route may also own work that is neither the model nor the page.** Where the
model's answer is only the middle of the job, the rest lives in a **pure module**
under `src/vision/` that imports no runtime, no worker and no canvas — which is
what makes it testable exactly rather than approximately: `tile.ts` (overlapping
tiles and seam blending for super-resolution), `pointCloud.ts` (the unprojection
behind image-to-3D), `matte.ts` (alpha compositing for background removal) and
`resample.ts` (the bicubic baseline). Every one of them fails by producing a
*plausible picture* rather than an error, so an assertion over the arithmetic is
the only thing that catches it — see `docs/roadmaps/vision.md` §3.13–§3.15.

`src/text/` is almost entirely that kind of module, because an NLP page's own
arithmetic outweighs its model plumbing: `offsets.ts` (walking a tokenizer's pieces
back along the source, and returning `null` rather than guessing on a mismatch),
`highlight.ts` (slicing the original string by character offset — never rebuilding it
from tokens), `mask.ts` (the mask token as data, never a literal) and `zeroShot.ts`
(label parsing and the derived pass count). Same failure shape as vision's: a
near-miss highlight reads as a styling bug rather than a wrong answer.

The same split holds outside vision, and for the same reason: `lib/cora.ts`
(decoding a CSR graph), `lib/graphLayout.ts` (force-directed placement),
`lib/random.ts` (the seeded streams every reproducible run depends on) and
`components/graph/GraphCanvas.tsx`'s exported `layoutToPixels` are all pure, and
all fail by drawing something that looks fine. **`/graph` is the one route with no
checkpoint at all** — its model is WGSL written here and trained in the tab, which
is why the hand-written row above now carries a neural network rather than only
arithmetic. See `docs/roadmaps/graph.md`.

Two siblings share that encoder and add one pure module each, with the same
property: `lib/edgeSplit.ts` (`/link-prediction` — which citations the model may
aggregate over) and `lib/proteins.ts` (`/graph-classification` — 1113 graphs joined
into one disjoint union). Both fail silently and in a flattering direction: a
held-out edge left in the graph pushes AUC *up*, and an edge leaking between two
proteins trains without complaint. **`/graph-classification` is also the one route
in the repo that downloads a dataset rather than a checkpoint** — 2 MB from the
Hub, cached in its own IndexedDB database so it cannot collide with the Training
page's.

**`/image-to-3d` is the one route where both client-side runtimes appear on the
same page, and they still do not mix.** Inference is Transformers.js in
`src/vision/`; the render pass is hand-written WGSL in `src/webgpu/`
(`pointRenderer.ts`, the repo's first *render* pipeline — everything else there is
compute). They meet in the route as a plain `Float32Array`, and neither module
imports the other, so neither one's rule bends.
See `docs/explanations/webgpu-inference.md` → **Two runtimes on one page**.

The third row exists because neither model has a Transformers.js task: both repos
publish a bare graph, so everything around it is ours. For DeepFilterNet3 that is
the STFT, ERB filterbank, feature normalisation, deep filtering and overlap-add;
for Silero it is the recurrent frame loop (a 576-sample window per 32 ms frame,
with the state tensor carried between calls). The two audio runtimes share one ORT
build — see `docs/guides/adding-a-model.md` §9. The runtimes never mix inside a
single module.

---

## Data Flow

### In-browser inference flow (WebGPU)

```
Playground route
  └─► useModels() ─► GET /api/registry/models/  (catalog metadata only)
  └─► useGpuBenchmark() / model runner
        └─► workerClient.ts  (postMessage, transfer input buffers)
              └─► Web Worker (worker.ts)
                    └─► runtime.ts
                          ├─ getGPUDevice()            (device.ts)
                          ├─ createComputePipeline()   (pipeline.ts, WGSL)
                          ├─ upload storage buffers     (buffers.ts)
                          ├─ dispatchWorkgroups()       → User's GPU
                          └─ readBackFloat32()          (buffers.ts)
        └─◄ result posted back (output buffer transferred)
  └─► POST /api/registry/runs/  (optional: report metrics)
```

Weights referenced by `ModelCard.weights_url` are fetched by the client from a
model host/CDN — not proxied through Django.


### Authenticated request flow

```
Component
  └─► useQuery / useMutation
        └─► API function (src/api/)
              └─► Axios client (src/api/client.ts)
                    ├─ attaches Authorization header
                    └─► /api/<endpoint>/ (Django backend)
                              └─► DRF view
                                    └─► service function
                                          └─► Django ORM → PostgreSQL
```

### Response flows back up the same chain, populating the Query cache, which triggers React re-renders.

---

## Environment Configuration

| Variable | Where | Purpose |
|----------|-------|---------|
| `SECRET_KEY` | `.env` | Django secret key |
| `DATABASE_URL` | `.env` | PostgreSQL connection string |
| `DJANGO_SETTINGS_MODULE` | `.env` | Which settings file to load |
| `CORS_ALLOWED_ORIGINS` | `.env` | Frontend origin(s) allowed cross-origin |
| `VITE_API_BASE_URL` | `.env` | Axios base URL. Empty by default: the app calls `/api` same-origin |
| `VITE_API_PROXY_TARGET` | `.env` | Where the Vite dev server proxies `/api` (default `http://localhost:8006`) |

Development config is **one `.env` in the project root**, shared by both halves
(#61): Django reads `../.env` from `core/settings/base.py`, Vite reads it through
`envDir`, and `docker-compose.yml` hands it to every service. The halves still
share no code — a shared config file is not a shared module, and only `VITE_*`
keys are ever inlined into the client bundle (`envExposure.test.ts` builds
against a sentinel to prove it). Production reads a separate `.env.prod`, passed
to `docker-compose.prod.yml` with `--env-file`.

Neither file is **ever committed**. `.env.example` and `.env.prod.example` are
the templates and the source of truth for which variables exist.
