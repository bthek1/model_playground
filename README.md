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

New here? Read [onboarding](docs/guides/onboarding.md), then the
[architecture](docs/explanations/architecture.md).

| Folder | Pages |
|---|---|
| **Standards**: the rules | [Backend](docs/standards/backend.md) · [Frontend](docs/standards/frontend.md) · [API contracts](docs/standards/api-contracts.md) · [Task page pattern](docs/standards/model-page-pattern.md) · [Model visualization](docs/standards/model-visualization.md) · [Documentation and plans](docs/standards/documentation.md) |
| **Guides**: how to do it | [Local setup](docs/guides/local-setup.md) · [Add a task page](docs/guides/adding-a-task-page.md) · [Add a model](docs/guides/adding-a-model.md) · [End-to-end tests](docs/guides/e2e-testing.md) · [Celery](docs/guides/celery_setup.md) · [Deployment](docs/guides/deployment.md) · [AI guardrails](docs/guides/ai-guardrails.md) |
| **Explanations**: how it works | [WebGPU inference](docs/explanations/webgpu-inference.md) · [Auth flow](docs/explanations/auth-flow.md) · [System panel](docs/explanations/telemetry-panel.md) · [Analytics](docs/explanations/analytics.md) · [Legal](docs/explanations/legal.md) |
| **Modules**: what each one has settled | [WebGPU](docs/modules/webgpu.md) · [Graph](docs/modules/graph.md) · [Audio and shared rules](docs/modules/audio.md) · [Vision](docs/modules/vision.md) · [Multimodal](docs/modules/multimodal.md) · [Text](docs/modules/text.md) · [Tabular](docs/modules/tabular.md) · [Forecasting](docs/modules/forecast.md) · [Discrete maths](docs/modules/theory.md) · [Reinforcement learning](docs/modules/rl.md) · [Deployment and SEO](docs/modules/deployment.md) · [Routes cut for size](docs/modules/cut-routes.md) |
| **Roadmaps**: each category's record | [Audio](docs/roadmaps/audio.md) · [Vision](docs/roadmaps/vision.md) · [Graph](docs/roadmaps/graph.md) · [Multimodal](docs/roadmaps/multimodal.md) · [NLP](docs/roadmaps/nlp.md) · [Tabular](docs/roadmaps/tabular.md) · [Reinforcement learning](docs/roadmaps/rl.md) · [Hub task taxonomy](docs/model-task-categories.md) |

Plans and decisions are GitHub issues with the
[`plan`](https://github.com/bthek1/model_playground/issues?q=is%3Aissue+label%3Aplan) label. Research for
categories with no page yet has the
[`roadmap`](https://github.com/bthek1/model_playground/issues?q=is%3Aissue+label%3Aroadmap) label.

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
├── backend/          Django REST API: accounts, health check, model registry
├── frontend/         React SPA and every inference runtime
├── infra/            Pulumi: the static site and its CI identity
├── docs/             Project knowledge base
├── AGENTS.md         Rules for AI coding agents
├── justfile          Every command
└── docker-compose.yml
```

The full tree is in [`architecture.md`](docs/explanations/architecture.md#frontend-structure).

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
