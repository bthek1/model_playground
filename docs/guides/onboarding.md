# Developer Onboarding

Welcome to the project. This guide gives you everything you need to understand the codebase and start contributing.

---

## Repository Layout

```
/
├── backend/          Django REST Framework API (Python 3.13)
├── frontend/         React SPA (TypeScript, Vite)
├── docs/             Project knowledge base
│   ├── standards/    API contracts, coding conventions
│   ├── modules/      Rules and findings for each frontend module
│   ├── guides/       How-to guides (setup, deployment)
│   ├── roadmaps/     Per-category roadmaps for categories with shipped routes
│   └── explanations/ Concept backgrounds, design rationale
└── docker-compose.yml  Local dev orchestration
```

Backend and frontend are **completely decoupled**. They communicate only via the HTTP API. Neither project imports code from the other.

---

## First Steps

1. **Get the stack running.** Follow [docs/guides/local-setup.md](local-setup.md) to start all services.
2. **Read the API contract.** All current endpoints are documented in [docs/standards/api-contracts.md](../standards/api-contracts.md).
3. **Understand the auth flow.** Read [docs/explanations/auth-flow.md](../explanations/auth-flow.md) — it explains how JWT tokens are obtained, stored, and refreshed.
4. **Understand the architecture.** Read [docs/explanations/architecture.md](../explanations/architecture.md) for the big picture.

---

## Backend Overview

- **Language / runtime:** Python 3.13, managed by [uv](https://github.com/astral-sh/uv)
- **Framework:** Django 5 + Django REST Framework
- **Auth:** JWT via `djangorestframework-simplejwt`
- **Database:** PostgreSQL 16 (SQLite in tests)
- **Settings:** Split by environment — `core/settings/base.py`, `dev.py`, `prod.py`, `test.py`
- **Apps:** All domain apps live under `backend/apps/`

Key conventions:
- Views are class-based (`APIView`/`ViewSet`) — no function-based views
- Business logic lives in `services.py`, not in views
- Models use UUIDs as primary keys
- Config via `django-environ` — never hardcode secrets

---

## Frontend Overview

- **Language / runtime:** TypeScript, Node 20, bundled with Vite
- **Framework:** React 19
- **Routing:** TanStack Router (file-based, under `src/routes/`)
- **Server state:** TanStack Query v5 (`useQuery`, `useMutation`)
- **HTTP client:** Axios with a JWT interceptor (`src/api/client.ts`)
- **Styling:** Tailwind CSS v4 + shadcn/ui (`src/components/ui/`)
- **Forms:** React Hook Form + Zod (`src/schemas/`)
- **Global state:** Zustand with immer (`src/store/`)
- **Testing:** Vitest + React Testing Library + MSW (`just fe-test`); Playwright end-to-end (`just fe-e2e`)
- **Query keys:** Centralised in `src/api/queryKeys.ts`
- **In-browser inference:** `src/webgpu/` (hand-written WGSL) and the per-modality folders
  `src/audio/`, `src/vision/`, `src/multimodal/` and `src/text/` (pretrained checkpoints on Transformers.js / ONNX Runtime
  Web). Every task page follows the Select → Load → Run → Output contract in
  [`../standards/model-page-pattern.md`](../standards/model-page-pattern.md); the shared
  plumbing — backend probe, size guardrail, worker lifecycle — is `src/model/`, and a new
  modality imports it rather than copying it. See [`../roadmaps/`](../roadmaps/)
  for what each category shipped and [`../modules/`](../modules/) for each module's rules.

Key conventions:
- Functional components only — no class components
- No business logic in components — extract to `src/hooks/`
- All API types defined in `src/types/` matching API contracts
- Zod schemas in `src/schemas/` — one file per domain
- Use `cn()` from `src/lib/utils.ts` for all conditional `className` merging
- `any` is banned — TypeScript strict mode

---

## Making Changes

### Adding a new backend endpoint

1. Identify the domain app under `backend/apps/`, or create a new one
2. Add model changes → run `just be-makemigrations <app>`
3. Add serializer in `serializers.py`, business logic in `services.py`, view in `views.py`
4. Register the URL in `urls.py` and wire into `core/urls.py`
5. Update `docs/standards/api-contracts.md` with the new endpoint

### Adding a new frontend route

1. Create a file in `src/routes/` — TanStack Router auto-generates the route tree
2. Add any API call functions in `src/api/`
3. Add query keys to `src/api/queryKeys.ts`
4. Add TypeScript types to `src/types/`
5. If reusable logic is needed, extract to `src/hooks/`

### Changing the API contract

Any change to request/response shapes must be reflected in `docs/standards/api-contracts.md` as part of the same commit.

---

## Commit and Branch Conventions

- **`develop` is where code is written; `main` is what has shipped.** Commit the work for an
  issue straight onto `develop` — there is no branch per issue, because the issues here are
  phased plans that touch the same files days apart and the per-issue branches ended up
  conflicting with each other rather than with `main`
- **An issue finishes on `develop`**: every phase ticked, the tests green and the commits on
  `develop`, then close it. Merging is a separate release step:
  `git switch main && git merge --no-ff develop`, then push
- Branch names, for the times a branch *is* wanted (a throwaway spike, or work that must be
  reviewed as its own PR): `feat/<topic>`, `fix/<topic>`, `chore/<topic>`, branched from
  `develop` and merged back into it
- Commit messages: imperative present tense — "Add user registration endpoint"
- Docs changes travel with code changes in the same commit
- Never work directly on `main` — this holds double for an AI assistant, whose git fence is
  documented in [`ai-guardrails.md`](ai-guardrails.md)
- Commit or stash your own work before starting an assistant session, so there's a clean line
  between your changes and its changes

---

## Useful Commands

```bash
# Start everything
docker compose up
# or with the task runner:
just up

# Backend shell
docker compose exec backend python manage.py shell

# Run backend migrations
just be-migrate
# or directly:
docker compose exec backend python manage.py migrate

# Run backend tests
just be-test
# or directly:
cd backend && uv run pytest

# Create new migrations
just be-makemigrations <app>

# Lint / format backend
just be-lint
just be-fmt

# Run frontend tests
just fe-test

# Frontend type check + bundle
just fe-build

# Frontend lint
just fe-lint
```
