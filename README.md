<img src="frontend/public/icon-192.png" alt="" width="76" align="left" hspace="12" vspace="4" />

# Model Playground

<br clear="left" />

**Live: [playground.benedictthekkel.com](https://playground.benedictthekkel.com)** — every model runs in your browser; nothing you give it is uploaded.


Run machine-learning models — LLMs, computer vision, and custom networks —
**directly in the browser on your own GPU or CPU**. Custom kernels run on raw WebGPU
(WGSL compute shaders, no ML framework), and pretrained models run on Transformers.js
and ONNX Runtime Web. A decoupled monorepo:

- **`backend/`** — Django REST Framework API (Python 3.13, PostgreSQL, Celery).
  A **model registry**: serves the catalog and stores inference-run metadata.
  It does **not** run inference.
- **`frontend/`** — React 19 SPA (TypeScript, Vite, TanStack Router, TanStack
  Query). Owns the **WebGPU runtime** (`src/webgpu/`); inference runs client-side
  in a Web Worker.

Model weights are fetched by the browser from a model host/CDN — never proxied
through Django. See [`docs/explanations/webgpu-inference.md`](docs/explanations/webgpu-inference.md).

---

## Quick Start

```bash
# 1. Clone
git clone <repo-url> && cd model_playground

# 2. Create env files
cp .env.example .env      # one file for both halves (just env-init)

# 3. Start everything
docker compose up

# 4. Run migrations (first time)
docker compose exec backend python manage.py migrate
```

| Service | URL |
|---------|-----|
| Frontend | https://localhost:5180 |
| Backend API | http://localhost:8006/api/ |
| Django admin | http://localhost:8006/admin/ |
| Health check | http://localhost:8006/api/health/ |

The dev server is HTTPS with a self-signed certificate (your browser will warn
once): `navigator.gpu` is only exposed in a secure context, so plain HTTP hides
WebGPU entirely.

---

## Documentation

| Doc | Description |
|-----|-------------|
| [docs/explanations/architecture.md](docs/explanations/architecture.md) | **Start here** — monorepo structure, the two client-side runtimes, design decisions |
| [docs/explanations/webgpu-inference.md](docs/explanations/webgpu-inference.md) | How in-browser inference works (raw WebGPU pipeline) |
| [docs/guides/adding-a-model.md](docs/guides/adding-a-model.md) | Add a model: WGSL kernel + registry entry |
| [docs/guides/local-setup.md](docs/guides/local-setup.md) | Full local dev setup (Docker + without Docker) |
| [docs/guides/deployment.md](docs/guides/deployment.md) | **Putting it on the internet** — the single-origin/TLS requirement and why, compose stack, env vars, backups |
| [docs/guides/onboarding.md](docs/guides/onboarding.md) | New developer orientation |
| [docs/guides/ai-guardrails.md](docs/guides/ai-guardrails.md) | How AI assistants are fenced off: git guardrails first, `.claude/settings.json` second |
| [docs/modules/](docs/modules/) | What each frontend module has settled: its rules, its traps and the measurements behind them |
| [docs/standards/backend.md](docs/standards/backend.md) | Backend conventions |
| [docs/standards/frontend.md](docs/standards/frontend.md) | Frontend conventions |
| [docs/standards/documentation.md](docs/standards/documentation.md) | Where knowledge goes, writing style, and the plan template |
| [docs/standards/api-contracts.md](docs/standards/api-contracts.md) | All API endpoints, request/response shapes |
| [docs/explanations/auth-flow.md](docs/explanations/auth-flow.md) | JWT auth flow end to end |
| [docs/explanations/analytics.md](docs/explanations/analytics.md) | Product analytics: anonymous, and off unless the build has a key |
| [docs/explanations/legal.md](docs/explanations/legal.md) | Privacy notice, terms, model licences and third-party notices |
| [docs/explanations/telemetry-panel.md](docs/explanations/telemetry-panel.md) | The system panel: what a browser can measure, and what it cannot |
| [docs/guides/celery_setup.md](docs/guides/celery_setup.md) | Celery + Redis async task setup |
| [docs/guides/adding-a-task-page.md](docs/guides/adding-a-task-page.md) | Turn a sidebar task into a working browser route, end to end |
| [docs/standards/model-page-pattern.md](docs/standards/model-page-pattern.md) | The four-slot contract every task page implements: Select → Load → Run → Output |
| [docs/standards/model-visualization.md](docs/standards/model-visualization.md) | How a model and its internals are drawn (schematics, heatmaps, param chips) |
| [docs/guides/e2e-testing.md](docs/guides/e2e-testing.md) | Playwright end-to-end tests, including the `@slow` real-weights specs |
| [docs/roadmaps/audio.md](docs/roadmaps/audio.md) | **The Audio category, task by task** — five shipped routes, the shared plumbing the other categories build on, and the sixth that was cut for size |
| [docs/roadmaps/vision.md](docs/roadmaps/vision.md) | **The Computer Vision category, task by task** — thirteen shipped routes, what each one settled, and why the rest stay on a server |
| [docs/roadmaps/graph.md](docs/roadmaps/graph.md) | **Graph ML, complete** — three routes with no checkpoint at all: the network is WGSL and is trained in the tab |
| [docs/roadmaps/multimodal.md](docs/roadmaps/multimodal.md) | **Multimodal, complete as scoped** — three vision-language routes over one engine, `q4f16`, streaming, video frames |
| [docs/roadmaps/nlp.md](docs/roadmaps/nlp.md) | **The NLP category, task by task** — eleven shipped routes, and why encoders are free while decoders are a budget |
| [docs/roadmaps/tabular.md](docs/roadmaps/tabular.md) | **Tabular, complete as scoped** — three routes, with models fitted in the tab on your own CSV |
| [docs/roadmaps/rl.md](docs/roadmaps/rl.md) | **Reinforcement Learning, complete as scoped** — two routes that train on the CPU while you watch |
| [docs/model-task-categories.md](docs/model-task-categories.md) | The Hugging Face task taxonomy, as the vocabulary for `ModelCard` categories |
| [GitHub issues → `plan`](https://github.com/bthek1/model_playground/issues?q=is%3Aissue+label%3Aplan) | Phased feature plans and ADRs — open is active, closed is the record |
| [GitHub issues → `roadmap`](https://github.com/bthek1/model_playground/issues?q=is%3Aissue+label%3Aroadmap) | Per-category research for the categories not yet built. A roadmap graduates to `docs/roadmaps/` once its first route ships — all seven categories with shipped routes already have |

**AI assistants:** [AGENTS.md](AGENTS.md) holds the rules for every coding agent. [CLAUDE.md](CLAUDE.md) only imports it.

---

## Deployment

```bash
cp .env.prod.example .env.prod   # DOMAIN, SECRET_KEY, ALLOWED_HOSTS, CSRF_TRUSTED_ORIGINS, …
just secret-key          # generates a SECRET_KEY
just up-prod             # Caddy (TLS) -> nginx (SPA + /api) -> gunicorn
just deploy              # pull, rebuild, restart
```

Two things about this app in particular:

- **It must be served over HTTPS from a single origin.** `navigator.gpu` only
  exists in a secure context, so an HTTP deploy makes every model page report
  "WebGPU unsupported" on hardware that supports it — and `src/api/client.ts`
  deliberately calls `/api` on its own origin. Caddy handles certificates
  automatically; nginx forwards `/api` to Django.
- **Model weights never touch the server.** The browser fetches them from the
  Hugging Face CDN, so there is no model hosting to arrange and traffic scales
  with page views, not with model usage.

Full detail, including backups and the `X-Forwarded-Proto` chain:
[`docs/guides/deployment.md`](docs/guides/deployment.md).

---

## Project Structure

```
/
├── backend/          Django REST API
│   ├── core/         Settings, URLs, WSGI
│   ├── apps/         Domain applications
│   │   ├── accounts/ User model (email-based), registration, JWT auth
│   │   ├── pages/    Health check
│   │   └── registry/ Model catalog (ModelCard) + inference-run metadata
│   └── manage.py
├── frontend/         React SPA
│   └── src/
│       ├── api/      Axios client, query keys, API functions
│       ├── webgpu/   Raw-WebGPU runtime (device, buffers, pipeline, worker, shaders/)
│       ├── audio/    Pretrained audio models (Transformers.js; enhance/ and vad/ on bare ONNX)
│       ├── vision/   Pretrained vision models (image I/O, canvas overlays; one generic
│       │              worker, plus an engine each for zero-shot, SAM, pose)
│       ├── multimodal/ Vision-language models (three routes over one streaming engine)
│       ├── text/     Pretrained NLP models (one generic worker, plus qa/ for the spans
│       │              the pipeline does not return)
│       ├── tabular/  Models fitted in the tab on the user's CSV
│       ├── forecast/ Forecasting baselines and backtest (no model, no worker)
│       ├── rl/       Reinforcement learning, trained in the tab on the CPU
│       ├── theory/   Discrete maths: graph walks and BFS
│       ├── model/    Shared task-page plumbing (backend probe, size guardrail, worker lifecycle)
│       ├── components/
│       │   ├── ui/       shadcn/ui components
│       │   ├── model/    The four-slot page shell (ModelPage, ModelPicker, …)
│       │   ├── viz/      Schematic + heatmap primitives
│       │   └── charts/   Lazy ECharts wrapper
│       ├── hooks/    Custom hooks (auth, useWebGPU, useAsr/useTts/useVad, useModels)
│       ├── lib/      cn() helper, date-fns wrappers
│       ├── routes/   TanStack Router file-based routes (incl. /playground)
│       ├── schemas/  Zod validation schemas
│       ├── store/    Zustand global state slices
│       └── types/    TypeScript types from API contracts
├── docs/             Project knowledge base
│   ├── standards/    Conventions, API contracts, page pattern, visualization
│   ├── modules/      Rules and findings for each frontend module
│   ├── guides/       How-to guides (setup, adding a model, adding a task page, E2E)
│   ├── roadmaps/     Per-category roadmaps for categories with shipped routes
│   └── explanations/ Architecture, WebGPU inference, auth flow
├── infra/            Pulumi: the static site and its CI identity
├── AGENTS.md         Rules for AI coding agents
└── docker-compose.yml
```

---

## Tech Stack

| Layer | Technology |
|-------|-----------|
| In-browser inference | Raw **WebGPU** + WGSL compute shaders, and Transformers.js / ONNX Runtime Web (Web Workers) |
| Backend language | Python 3.13 |
| Backend framework | Django 5 + Django REST Framework |
| Auth | JWT (`djangorestframework-simplejwt`) |
| Database | PostgreSQL 16 |
| Async tasks | Celery + Redis (`django-celery-results`, `django-celery-beat`) |
| Dependency manager | [uv](https://github.com/astral-sh/uv) |
| Frontend language | TypeScript |
| Frontend bundler | Vite |
| UI framework | React 19 |
| Routing | TanStack Router |
| Server state | TanStack Query v5 |
| HTTP client | Axios |
| Styling | Tailwind CSS v4 + shadcn/ui |
| Forms | React Hook Form + Zod |
| Global state | Zustand |
| Testing (frontend) | Vitest + React Testing Library (unit) · Playwright (end-to-end) |
| GPU types | @webgpu/types |
| Charts | ECharts (lazy) |
| Utilities | date-fns |
| Container | Docker Compose |
| Task runner | [just](https://github.com/casey/just) |
