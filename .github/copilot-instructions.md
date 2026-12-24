# Copilot Instructions

> This file describes the project conventions for GitHub Copilot. [`CLAUDE.md`](../CLAUDE.md)
> is the Claude Code counterpart and covers the same conventions — keep the two in sync.

## Project Overview
**Model Playground** — a web app for running ML models (LLMs, computer vision, custom networks)
**directly in the browser on the user's GPU/CPU**. Two client-side inference paths coexist: a
**raw-WebGPU runtime** (`src/webgpu/`, hand-written WGSL compute shaders) for custom kernels, and
**Transformers.js / ONNX Runtime Web** for running pretrained models (the audio and vision tasks) in the UI.
It is a monorepo containing a decoupled web application:
- `backend/` — Django REST Framework API (Python) with PostgreSQL and Celery. Acts as a **model
  registry** (catalog metadata + inference-run records); it does **not** run inference.
- `frontend/` — React SPA built with Vite (TypeScript) with TanStack Query + TanStack Router,
  Tailwind CSS, shadcn/ui, React Hook Form + Zod, Zustand, Vitest. Owns the **WebGPU runtime**
  in `src/webgpu/`; inference runs client-side in a Web Worker.

The backend exposes only API endpoints. The frontend consumes them via HTTP. Model weights are
fetched by the browser from a model host/CDN (`ModelCard.weights_url`), never proxied through
Django. They are developed and deployed independently.

This began as a generic Django+React template, so keep shared infrastructure generic and reusable —
prefer documented conventions over one-off solutions. WebGPU inference is the domain focus; see
`docs/explanations/webgpu-inference.md`.

---

## Backend (`backend/`)

**Stack:** Python 3.13, Django 5.1+, Django REST Framework, PostgreSQL, psycopg3, JWT auth (simplejwt), Celery + Redis (async tasks), django-environ, uv (package manager), ruff (lint/format), mypy (type checking), pytest + pytest-django

**Conventions:**
- All endpoints are prefixed with `/api/`
- Use class-based views (`APIView`, `generics.*`, or `ViewSet`) over function-based views
- Serializers live in `serializers.py`, business logic in `services.py`, not in views
- Use `get_object_or_404` and DRF's exception handling — never raw try/except for HTTP errors
- All responses use DRF's `Response` object — never `JsonResponse`
- Models use UUIDs as primary keys (`models.UUIDField(default=uuid.uuid4, editable=False)`)
- Use `select_related` / `prefetch_related` to avoid N+1 queries
- Database migrations live in `apps/<appname>/migrations/` — always run `makemigrations` after model changes
- Environment config via `django-environ` — never hardcode secrets or DB credentials
- `AUTH_USER_MODEL = "accounts.CustomUser"` — always use `get_user_model()`, never import `User` directly

**Auth model:** `CustomUser` extends `AbstractUser` with email as `USERNAME_FIELD` (no `username` field).
```python
# Correct — get the custom user model
from django.contrib.auth import get_user_model
User = get_user_model()
```

**Database:**
- PostgreSQL via `psycopg[binary]` (psycopg3)
- Connection configured entirely through `DATABASE_URL` env var
- Use `django.db.models.indexes` for frequently queried fields
- Prefer `bulk_create` / `bulk_update` for batch operations

**Auth:** JWT via `rest_framework_simplejwt`. Protected routes use `IsAuthenticated` permission class.
Token endpoints: `POST /api/token/` and `POST /api/token/refresh/`.

**Settings:** Split into `core/settings/base.py`, `dev.py`, `prod.py`, `test.py`.
```python
# base.py pattern
import environ
env = environ.Env()
environ.Env.read_env(BASE_DIR.parent / ".env")  # the one root .env (#61)

DATABASES = {'default': env.db('DATABASE_URL')}
AUTH_USER_MODEL = "accounts.CustomUser"
```

**Testing:**
- Run with `just be-test` or `cd backend && uv run pytest`
- Test settings: `DJANGO_SETTINGS_MODULE = "core.settings.test"` (SQLite, fast password hasher)
- Use `factory-boy` + `faker` for fixtures, `freezegun` for time mocking
- Fixtures go in `conftest.py` (app-level or root `backend/conftest.py`)
- Test markers: `slow`, `integration`, `development`
- Coverage: `just be-test-cov`

**Code quality:**
- Lint: `just be-lint` (`ruff check`)
- Format: `just be-fmt` (`ruff format`)
- Type check: `uv run mypy .`

**API docs:** `drf-spectacular` is installed. Schema at `/api/schema/`, Swagger UI at `/api/schema/swagger-ui/`.

**Async tasks — Celery:**
- Broker is Redis; results are stored in Postgres via `django-celery-results` (`CELERY_RESULT_BACKEND = "django-db"`)
- Periodic schedules are managed in Django admin via `django-celery-beat` (`DatabaseScheduler`)
- The Celery app lives in `core/celery.py`; tasks live in `apps/<appname>/tasks.py` and are auto-discovered
- Define tasks with `@shared_task` so they don't import the app instance directly
- Run locally with `just celery-up` (worker + beat via Docker) or `just celery-worker` (worker outside Docker); `just flower` starts the Flower monitoring UI on port 5555
- Full setup and the DRF dispatch/poll/revoke pattern: `docs/guides/celery_setup.md`

**Model registry (`apps/registry/`):**
- The catalog of browser-runnable models: `ModelCard` (metadata, `weights_url`, free-form `config`)
  and `InferenceRun` (client-reported run metrics). Exposed under `/api/registry/` via DRF
  `ViewSet`s + a `DefaultRouter` (`ModelCardViewSet`, `InferenceRunViewSet`).
- Permissions: public read of public models; auth-gated create/update; users see only their own runs.
- **The backend never runs inference** — it stores metadata only. `services.record_inference_run()`
  persists what the client reports. Endpoints: `docs/standards/api-contracts.md`.

---

## Frontend (`frontend/`)

**Stack:** React 19, TypeScript ~6.0, Vite 8 (dev server on `:5180`), TanStack Router, TanStack Query v5, Axios, Tailwind CSS v4, shadcn/ui (`base-nova` style on `@base-ui/react`), React Hook Form, Zod, Zustand (+ Immer), Vitest + MSW, date-fns, ECharts, react-markdown. ESLint 10.

**Conventions:**
- Functional components only — no class components
- All API calls go through `src/api/client.ts` (Axios instance with JWT interceptor). Its base URL is **empty by default** — requests hit `/api` on the page's own origin and the Vite dev server proxies them to `VITE_API_PROXY_TARGET`, so LAN/HTTPS access isn't blocked by mixed content, CORS, or Local Network Access
- **Server state** managed exclusively by TanStack Query (`useQuery`, `useMutation`, `useInfiniteQuery`)
- **Global/UI state** managed by Zustand stores in `src/store/` — never store server data in Zustand
- **Routing** managed by TanStack Router — file-based routes under `src/routes/`
- **Local component state** managed by `useState` / `useReducer`
- Co-locate component tests in the same folder as the component (`ComponentName.test.tsx`)
- No business logic in components — extract to custom hooks in `src/hooks/`
- Use TypeScript strictly — no `any`, define response types from API contracts in `src/types/`
- Query keys are defined as constants in `src/api/queryKeys.ts`
- Use `cn()` from `src/lib/utils.ts` for all conditional `className` merging (wraps `clsx` + `tailwind-merge`)
- All path imports use the `@/` alias (resolves to `src/`) — never use relative `../../` imports across feature boundaries
- shadcn/ui components live in `src/components/ui/` — copy-paste via `npx shadcn@latest add <component>`, never modify generated files directly

**Styling — Tailwind CSS + shadcn/ui:**
```ts
// src/lib/utils.ts — always use cn() for conditional classes
import { clsx, type ClassValue } from 'clsx'
import { twMerge } from 'tailwind-merge'

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs))
}
```
- Tailwind CSS v4: CSS-first config via `@import "tailwindcss"` in `src/index.css` — no `tailwind.config.js`
- shadcn/ui uses CSS variables for theming — do not override them with arbitrary Tailwind values
- Install new shadcn/ui components with `npx shadcn@latest add <component>` (the `base-nova` style in `components.json` pulls Base UI versions)

**shadcn + Base UI (`@base-ui/react`, not Radix):**
- Components are built on Base UI primitives — there is **no Radix `<Slot>` and no `asChild`**. To render a primitive as another element, pass a `render` prop: `<Button render={<Link to="/x" />} />`, not `<Button asChild><Link/></Button>`.
- **forwardRef gotcha:** Base UI components are React 19 components that take `ref` as a normal prop — they do **not** use `React.forwardRef`. Our `ui/` wrappers must spread `{...props}` (which carries `ref`) straight onto the primitive and must not re-introduce `forwardRef`. This is what lets RHF's `{...field}` (which includes a `ref`) bind to `<Input>` correctly.
- **input/FormControl gotcha:** `FormControl` has no `Slot` to clone its child. It uses Base UI's `useRender` to merge ARIA/id props onto its child, so `FormControl` must wrap **exactly one** React element (e.g. `<FormControl><Input {...field} /></FormControl>`) — not a string, fragment, or multiple children.

**Forms — React Hook Form + Zod:**
```ts
// Define schema in src/schemas/<domain>.ts
import { z } from 'zod'
export const loginSchema = z.object({
  email: z.string().email(),
  password: z.string().min(8),
})
export type LoginSchema = z.infer<typeof loginSchema>

// Use in component
import { useForm } from 'react-hook-form'
import { zodResolver } from '@hookform/resolvers/zod'
const form = useForm<LoginSchema>({ resolver: zodResolver(loginSchema) })
```
- Zod schemas live in `src/schemas/` (one file per domain)
- Always use shadcn/ui `Form`, `FormField`, `FormItem`, `FormMessage` primitives — they wrap RHF context

**Global state — Zustand:**
```ts
// src/store/ui.ts
import { create } from 'zustand'
import { immer } from 'zustand/middleware/immer'

interface UIState {
  sidebarOpen: boolean
  setSidebarOpen: (open: boolean) => void
}

export const useUIStore = create<UIState>()(immer((set) => ({
  sidebarOpen: true,
  setSidebarOpen: (open) => set((s) => { s.sidebarOpen = open }),
})))
```
- One file per concern: `src/store/ui.ts`, `src/store/auth.ts`, etc.
- Use `immer` middleware for state mutations
- Never put server-fetched data in Zustand — that belongs in TanStack Query

**TanStack Query patterns:**
```ts
// Always define query keys centrally
export const queryKeys = {
  users: {
    all: ['users'] as const,
    detail: (id: string) => ['users', id] as const,
  },
}

// Mutations always invalidate relevant queries on success
const mutation = useMutation({
  mutationFn: createUser,
  onSuccess: () => {
    queryClient.invalidateQueries({ queryKey: queryKeys.users.all })
  },
})
```

**TanStack Router patterns:**
```ts
// Routes are type-safe — use useParams(), useSearch() from TanStack Router
// Loaders fetch data before render using the QueryClient
export const Route = createFileRoute('/users/$userId')({
  loader: ({ params }) =>
    queryClient.ensureQueryData(userDetailQuery(params.userId)),
  component: UserDetail,
})
```

**Testing — Vitest + React Testing Library + MSW:**
- Run with `just fe-test` or `cd frontend && npm test`
- Test environment: `happy-dom` (configured in `vite.config.ts`) — the only DOM environment; `jsdom` was installed alongside it for a while, unused, and has been removed
- Setup file: `src/test/setup.ts` — imports `@testing-library/jest-dom`, starts the MSW server, and installs an in-memory `localStorage`/`sessionStorage` polyfill (Node ≥25 ships a stub `localStorage` that shadows the DOM env's)
- HTTP-level mocking via MSW: default handlers in `src/test/handlers.ts`, shared server in `src/test/server.ts`. Override per-test with `server.use(...)`. Unhandled requests are bypassed, so module-level Axios mocks still work.
- Co-locate tests with the component/hook they test: `Button.test.tsx` next to `Button.tsx`
- Mock Axios at the module level, or intercept at the network level with MSW — never make real HTTP calls in tests
- Zod schemas are tested as pure unit tests (no DOM)

**End-to-end testing — Playwright:**
- Run with `just fe-e2e` (or `cd frontend && npm run test:e2e`); `just fe-e2e-install` downloads the browsers once
- Specs live in `frontend/e2e/specs/**/*.spec.ts` — E2E is `*.spec.ts` under `e2e/`, Vitest is `*.test.tsx` under `src/`
- **Write a Vitest test by default.** Use Playwright only for what happy-dom can't do: routing/app shell, real-browser auth (JWT persistence, the silent 401 refresh), and WebGPU
- Import `test`/`expect` from `e2e/fixtures/base`, never from `@playwright/test` directly
- The default run is fully mocked — no Django, no Postgres. Specs tagged `@backend` are excluded unless you run `just fe-e2e-full` (which calls `just be-seed-e2e` first)
- Shared mock payloads live in `src/test/fixtures/models.ts`, imported by both the MSW handlers and the Playwright mock so the two layers can't drift
- **Never `page.route("**/api/**")`** — that glob also matches the dev server's own module URLs (`/src/api/client.ts`), replacing the app's API client with JSON so it never boots. Match on `url.pathname.startsWith("/api/")` instead
- The dev server is HTTPS with a self-signed cert (WebGPU needs a secure context), so `ignoreHTTPSErrors: true` is set on both `use` and `webServer`
- Keep the `test.include`/`test.exclude` block in `vite.config.ts` pinned to `src/` — Vitest's default glob would otherwise swallow the E2E specs
- WebGPU specs are their own project and skip when no GPU device is available; the graceful-degradation specs run everywhere
- No `waitForTimeout`, no order dependence; a new spec must pass three consecutive runs
- Full detail: `docs/guides/e2e-testing.md`

**Utilities:**
- Date formatting: `date-fns` — always import via `src/lib/date.ts` wrappers, never call `date-fns` directly in components
- Charts: **ECharts**, always via the lazy-loaded `src/components/charts/EChart.tsx` wrapper
  (`echarts` is heavy — keep it code-split with `lazy(() => import(...))`). One charting library,
  not two: Recharts was a listed alternative that nothing ever imported, and was removed
- Markdown / LLM output: render with the `src/components/Markdown.tsx` component (`react-markdown` + `remark-gfm`)
- **A dynamic `import()` of a module something else imports statically does nothing.**
  Rolldown says so — `[INEFFECTIVE_DYNAMIC_IMPORT] ... is dynamically imported by X but
  also statically imported by Y, dynamic import will not move module into another chunk` —
  and Rolldown reports it as a **warning, not an error** — so since #66 `vite.config.ts`
  turns it into a build failure. `useRanking` awaited `import("@/model/similarity")` while four other
  modules imported it statically: the module stayed in the entry chunk and the await
  bought nothing but a microtask on the dense-search path. Code-splitting works only if
  **every** importer is lazy, which is why `EChart.tsx` is a wrapper rather than a
  convention — one static import of `echarts` anywhere undoes it, and
  `npm run check:bundle` is what fails then. Grep for a module's other importers before
  reaching for `await import`
- **Routes are code-split automatically (#66).** `autoCodeSplitting` in the router's Vite
  plugin puts each route component in its own chunk. Measured: the entry plus the chunks it
  imports statically went **1,897 → 524 KB raw, 577 → 171 KB gzip**; Lighthouse mobile on
  `/home`, `/asr`, `/text-classification` went 77–87 → 97, LCP 4.05 → ~2.1 s. The rules:
  the router plugin comes **before `react()`**; splitting is **off under Vitest** (route
  tests read `Route.options.component` synchronously); **nothing outside `src/routes/`
  imports a route module** (`src/seo/preload.test.ts`); an **`INEFFECTIVE_DYNAMIC_IMPORT`
  warning fails the build** (`build.rolldownOptions.onwarn`). Each page's HTML preloads its
  own route chunk (`src/seo/preload.ts`, which throws for a page that did not split), and
  `e2e/specs/code-splitting.spec.ts` deep-loads every sitemap URL. `check:bundle` budgets
  the entry's **static closure** (560 KB raw / 185 KB gzip) and every route on top of it:
  225 KB gzip for the 17 vision/multimodal routes that carry Transformers.js, 40 for the rest.
- **Visualizing a model or its internal structure** follows the UI standard in
  `docs/standards/model-visualization.md` — a shared grammar of left-to-right stage/arrow
  schematics (`Stage`/`Arrow`/`ParamChip` in `components/viz/schematic.tsx`), canvas
  weight/activation heatmaps (diverging red=+ / blue=−, alpha=magnitude; `HeatmapTile` +
  `DivergingLegend` in `components/viz/heatmap.tsx`), a pan/zoom surface (`PanZoom` in
  `components/viz/PanZoom.tsx`, whose optional `onScaleChange` lets a canvas keep its strokes a
  constant size on screen), theme-token (`--chart-1…5`) colors resolved
  via `getCSSVar()`, and lazy charts. The Training route (`components/training/`) and Tensor route
  (`routes/tensor.tsx`) are the reference callers. Reuse those primitives; render the real
  `ModelCard`/weight data, not stock diagrams; pass both themes and every WebGPU status.
- **The system panel** (`src/telemetry/`, `components/telemetry/`, `components/layout/RightPanel.tsx`)
  reports **load and capacity, never utilisation**: a browser exposes no host CPU percent, no GPU
  utilisation and no VRAM. Every metric is `{ status: "ok", value }` or
  `{ status: "unavailable", reason }` — never a zero for "unknown" — and each card states what its
  number actually is. It samples nothing while closed or while the tab is hidden: one 1 Hz
  interval, ring buffers behind refs (not Zustand, not TanStack Query), the Cache Storage walk
  every 10th tick, a slow tick skipped rather than queued. Sparklines are inline SVG (§5), not
  ECharts. GPU bytes are a ledger, not a probe (`webgpu/allocations.ts`): free with
  `releaseBuffer()`, and the worker realm publishes its ledger over a `MessagePort` from
  `createWebGPUWorker()` (a `BroadcastChannel` would include other tabs). `useModelWorker` reports
  inflight + download bytes to `telemetry/activity.ts`; the worker envelope gains no telemetry
  variant. Full detail: `docs/explanations/telemetry-panel.md`
- **Product analytics** (`src/analytics/`, #60) records **what the app did, never what it was
  given**. Call only the facade (`track`, `pageview`); properties pass a closed allowlist
  (`schema.ts` — never `events.ts`, which EasyPrivacy blocks in dev: identifier-shaped strings, errors as an `errorKind` category, never the message)
  and `client.ts`'s `beforeSend` rebuilds every payload from a strict SDK list, with the URL
  replaced by origin + route pattern. Load/run events live once in `useModelWorker`; a bespoke
  trigger sends at most `feature_used` with a fixed enum — never a row count, column, file name,
  prompt or metric of the user's data. Off unless the build has `VITE_POSTHOG_KEY` (CI's shipped
  build only, a repository *variable*); off, nothing is imported. `posthog-js`
  (`module.slim.no-external`) is imported only in `analytics/client.ts`, only dynamically —
  `conventions.test.ts` and `check:bundle` enforce it, and `check:bundle` fails on any personal
  `phx_` key in `dist/`. Events go same-origin to `/ingest/*` (CloudFront ordered behaviour, own
  strip function, never `spa-rewrite`). The privacy guard is `e2e/specs/analytics.spec.ts`: a typed
  sentence and a fitted CSV in no *decoded* payload; PostHog drops headless browsers as bots, so
  the spec must look like a browser. Full detail: `docs/explanations/analytics.md`
- **Legal pages** (#62): `/privacy`, `/terms`, `/licences`, `/accessibility` are lazy routes
  linked by `LegalFooter` in `AppLayout`. Every list on them is rendered from data the code uses
  (`src/legal/recipients.ts`, `storage.ts`, `catalogues.ts`, `datasets.ts`) and gated on the same
  build flags as the behaviour, and a test fails when the code moves without the list: an
  undisclosed storage key, a catalogue missing from `MODEL_CATALOGUES`, a generative route whose
  `OutputPanel` lacks `generated=`. Model licences live in `src/model/licences.ts`, keyed by
  **Hub repo** (a mirror's licence is its upstream's — `from`, with `hub` the card's
  `license:` verbatim, checked by `just fe-e2e-models`); `ModelPicker` renders them, so routes
  wire nothing. The build writes `dist/THIRD-PARTY-NOTICES.txt`
  (`scripts/third-party-notices.mjs`, in both `plugins` and `worker.plugins`) and fails on a
  licence off its allowlist. Full detail: `docs/explanations/legal.md`

**Model pages (`src/model/`) — one pipeline, four slots:**
- Every task page is SELECT → LOAD → RUN → OUTPUT, specified in
  `docs/standards/model-page-pattern.md`. Shared worker plumbing is **`src/model/useModelWorker.ts`**
  (creation/teardown keyed on a `key` string, id-correlated pending table, the response switch).
- Two orthogonal state machines. **A**: `idle → loading → ready | error`, with `retry(overrides?)`
  from `error`, `cancel()` from `loading` back to `idle`, and a model change returning to `idle`;
  `progress` never moves `status`. **B**: per request,
  id-correlated — `running` is an **inflight count, not a boolean** (a boolean reports idle as soon as
  the first of two overlapping requests returns). An error with an `id` is a run failure and leaves
  `status === "ready"`; an id-less error is a load failure.
- Task hooks (`useAsr`, `useTts`, `usePipeline`, `useEnhance`, `useVad`) are **thin typed wrappers** over it — don't
  reimplement worker plumbing in a new hook.
- Worker messages share one envelope: `ModelRequest<TLoad, TRun>` / `ModelResponse<TResult>` in
  `src/model/types.ts`. Only the payload is task-specific; never rename the envelope fields.

**WebGPU inference (`src/webgpu/`) — raw WebGPU, no ML framework:**
- Models are **WGSL compute shaders** in `src/webgpu/shaders/`, imported as strings via Vite's
  `?raw` suffix (`import shader from "./shaders/x.wgsl?raw"`). Do **not** add Transformers.js,
  ONNX Runtime, or WebLLM *to this runtime* — its kernels are hand-written for control and a minimal
  bundle. That constraint is scoped to `src/webgpu/`: running **pretrained** models in the UI (audio
  ASR/TTS/classification, etc.) may use Transformers.js / ONNX Runtime Web on WebGPU or WASM. See
  `docs/guides/adding-a-model.md` §8.
- GPU types come from `@webgpu/types` (registered in `tsconfig.app.json` `types`).
- Pipeline (see `runtime.ts::runMatmul` for the reference): `getGPUDevice()` (memoised, re-acquires
  after device-lost) → `createComputePipeline(device, wgsl)` → storage/uniform buffers (`buffers.ts`)
  → bind group → `dispatchWorkgroups(ceil(dim/workgroupSize))` → `readBackFloat32`.
- **Run heavy compute in the Web Worker** (`worker.ts`), driven from the main thread by
  `workerClient.ts`, which transfers input/output `ArrayBuffer`s (zero-copy) and correlates responses
  by request id. Never block the UI thread with a dispatch.
- `capabilities.detectWebGPU()` never throws — it returns one of `unsupported` / `no-adapter` /
  `no-device` / `ready`. `ready` means a `GPUDevice` was actually acquired (it calls `requestDevice()`),
  not just that an adapter was listed. UI must degrade gracefully on every non-`ready` status.
- **`unsupported` usually isn't a real capability gap.** `navigator.gpu` is only exposed in a
  **secure context** (HTTPS or `localhost`) — so the dev server runs over HTTPS (`@vitejs/plugin-basic-ssl`),
  and a plain-HTTP LAN origin hides WebGPU. **Firefox on Linux/macOS** also needs `dom.webgpu.enabled`
  in `about:config`. See `docs/explanations/webgpu-inference.md` → "Browser support & requirements".
- Cross-check every new kernel against a CPU reference during development (see `useGpuBenchmark`).
- Adding a model = write the WGSL kernel + register a `ModelCard`. See `docs/guides/adding-a-model.md`.

**Model task pages — Select → Load → Run → Output:**

Every task route is the same four-stage pipeline: *pick a model, load its weights, run it on an input,
show the output*. The modality changes; the pipeline does not. Full contract in
`docs/standards/model-page-pattern.md` — read it before adding a task route.

```
  ┌────────┐    ┌──────┐    ┌─────┐    ┌────────┐
  │ SELECT │───▶│ LOAD │───▶│ RUN │───▶│ OUTPUT │
  └────────┘    └──────┘    └─────┘    └────────┘
   ModelPicker   ModelStatus  InputPanel  OutputPanel
```

- **Two state machines, kept orthogonal — never collapse them into one enum.**
  - *Load* (`status`, one per worker): `idle → loading → ready | error`. `progress` events are a
    self-loop on `loading`. `retry(overrides?)` goes `error → loading` (the overrides are merged into
    the `load` message — that is how "Retry on CPU" pins `{ backend: "wasm" }`); `cancel()` goes
    `loading → idle` with no error shown; changing the selected model tears the worker down and
    returns to `idle`.
  - *Run* (per request): id-correlated promises in a pending map. `running` is derived from an
    **in-flight count**, not a boolean — a boolean is wrong the moment two requests overlap.
  - The `id` on an error message is the discriminator: `id != null` is a run failure (`status` stays
    `ready`); `id == null` is a load failure (`status → error`).
- **Every task hook returns the same shape:** `status` / `idle` / `loading` / `ready` / `progress` /
  `loadProgress` / `loadedInMs` / `backend` / `load` / `retry` / `cancel` / `run` / `running` /
  `result` / `error`, plus whatever is genuinely task-specific. Wrap `model/useModelWorker.ts` — do not re-derive the pending map, the teardown,
  or the response switch per task.
- **The shell is `components/model/`:** `ModelPage` (four named slots — a route cannot reorder them
  or drop OUTPUT) with `ModelPicker` · `ModelStatus` · `InputPanel` · `OutputPanel`, plus
  `DeviceStatus` for pages whose LOAD is a GPU probe rather than a download (`/tensor`). Band labels
  stay generic (Model / Load / Input / Output) — naming a band after the task duplicates the field
  label beneath it and makes the region's accessible name ambiguous.
- **The arrangement is horizontal, not a single column** (model-page-pattern.md §4/§4a): SELECT +
  LOAD collapse into a ~20rem **setup rail**, and RUN + OUTPUT sit side by side as the **workbench**,
  so the result never lands below the fold. One column below `md`, a horizontal setup strip over
  side-by-side work columns at `md…xl`, all three columns at `xl`. Placement is by CSS-grid *area*,
  so **DOM order stays 1→2→3→4 at every breakpoint** — never reorder the source to move a band.
  Both work columns need `min-h-0 min-w-0` or the inner scroll won't engage and the page goes wide.
  The download estimate is quoted once, by `ModelPicker`; `ModelStatus` does not repeat it. Layout
  itself is asserted in Playwright — jsdom has no geometry, so route tests check presence and order
  only.
- **The route-to-shell wiring is shared too (#58, page-pattern §4c).** `model/useTaskSlots.ts` returns `picker`/`status` props to spread onto `ModelPicker`/`ModelStatus`, the error split as two **named** fields (`loadError`, `runError`), and re-probes the cache on `ready`; `components/model/RunButton.tsx` is the GENERATE trigger (spinner + running label, and it swallows a rejected `onRun` because the hook already reports it in OUTPUT). A route overrides one field *after* the spread rather than abandoning the helper; the bespoke pages (`/rl`, `/graph`, tabular) wire by hand where it does not fit. `useModelSelection` has no `onLoad`/`onCancel` any more — they were pass-throughs. Catalogue entry types extend `CatalogueEntry` (`model/catalogue.ts`: id/label/hint/params/bytes/backends, named once — `ModelPicker`'s `PickableModel` is now an alias) and task hooks look entries up with `useCatalogueEntry`. A ranked label list is `components/model/ScoreList.tsx` whatever the modality (`format="percent"` where a page reads that way); the graph pages share `components/graph/ArchPicker.tsx` and the `Fact`/`Score` cells in `components/viz/readout.tsx`. `src/__tests__/conventions.test.ts` reads the source and fails, naming the file, if a route that calls `useModelSelection` skips `useTaskSlots` or its test skips `describeTaskPageContract`, if a route hand-writes the error split, `useCacheRefresh` or a spinner trigger, or if a hook hand-writes the catalogue lookup.
- **Route tests start from `src/test/taskPage.tsx`** (#58): `idleTask`/`readyTask`/`loadingTask`/`loadErrorTask` build the mocked hook result, `routeComponent()` reads the page off the real `createFileRoute` (no router mock), and `describeTaskPageContract()` registers the checks identical on every page — no load on arrival, LOAD from slot 2, four slots with `output-empty`, GENERATE shut until `ready`, each error in its slot. It is **additive**: "choosing an input runs nothing" and "the input survives its run" stay in the route's own file. `token-classification.test.tsx` is the reference.
- **Testing one:** the slots expose a `data-testid` contract shared by Vitest and Playwright —
  `slot-1`…`slot-4`, `model-size-note`, `model-size-warning`, `model-ready`, `load-progress`,
  `load-cancel`, `model-cached-<id>`, `model-evict`, `device-ready`, `output-panel`, `output-empty`,
  `output-running`, `error-note`. Add to that table
  (model-page-pattern.md §8), never invent an ad-hoc id — `audio-input`/`audio-input-empty` are the
  audio input surface's pair. Each task page test covers: nothing downloads on mount (the hook is
  called with **no `autoLoad` argument**); a refresh leaves the page `idle` **even with the weights
  cached**; **choosing an input runs nothing** (pick a sample while `ready`, assert `run` was not
  called, then press the trigger and assert it was); **the input survives its run** (press twice —
  one decode, two `run` calls); `load`/`retry` fire from the LOAD slot; four slots render with an
  empty OUTPUT; the GENERATE trigger is gated on `ready` while the input sources are not; and each
  error is in its own slot. Playwright page objects mirror this — `ModelPageObject` is the base
  (its `run(name)` presses the RUN trigger), `AudioPage`/`TensorPage` extend it.
- **Testing a *task hook* is a different job from testing its route**, and one assertion
  carries most of it: **which model id reached the pipeline.** A task hook is a thin
  wrapper, so the bugs available to it are all of the form "the control changed a label and
  not the checkpoint" — `useTranslate` is the pure case, since a Marian pair *is* a
  direction, so a hook that accepted `{ from, to }` and dropped them would keep translating
  correctly in the direction it was built for and every output assertion would still pass.
  Assert `useTextPipeline` was called with `(meta.task, meta.id, autoLoad, meta.dtypes)`,
  across **every** catalogue entry rather than one. Two mechanics that matter: **hoist the
  `load` mock so it is stable across renders** — returning a fresh `vi.fn()` from the mock
  factory makes every re-render look like a new hook, and `setResult` re-renders, so "did
  it load" becomes unanswerable and a call-count assertion fails for the wrong reason; and
  **`expect.anything()` rejects `undefined`**, so an entry with no `dtypes` needs the real
  value (`meta.dtypes`) rather than a wildcard — worth asserting explicitly, since "no
  precision pin" is a catalogue answer and a pin arriving later should be a deliberate edit
  with a measurement behind it.
- **Reference implementations:** `routes/text-to-speech.tsx` (downloads weights),
  `routes/tensor.tsx` (compile-only), `routes/time-series-forecasting.tsx` (three bands).
  `routes/training.tsx` is the one **documented exception** — a full-bleed canvas HUD that keeps its
  own layout; see model-page-pattern.md §7 before copying it.
- **Two buttons spend anything: LOAD and GENERATE.** SELECT and INPUT are choices — free,
  reversible, committing to nothing. **Only LOAD loads** (`idle` is the default and `autoLoad`
  defaults to `false` everywhere): not on arrival, not on a model change, not on a refresh, and
  **not on a cache hit** — cached weights make the click cheap, not unnecessary, since they still
  cost memory, a GPU device and a warm-up. Show the size estimate and the large-model warning
  *first*. Compile-only tasks (a WGSL pipeline compile) are the one case that may pass
  `autoLoad: true`.
- **Only GENERATE runs.** Picking a sample, dropping a file, finishing a recording, placing a point
  on a picture, or editing a prompt/label/template beside the input all land in INPUT and stop.
  Thirteen vision routes used to run on decode, and the four audio routes had no input stage at all
  — browsing five samples cost five inferences and there was no way to re-run the clip you had.
  The **input sources are not gated on `ready`**; only the GENERATE trigger is. A control that
  merely re-reads a result in hand still re-derives without a press, because it spends nothing.
- **The input is held state.** `hooks/useImagePick.ts` / `hooks/useAudioPick.ts` with
  `components/vision/ImageSourcePanel.tsx` / `components/audio/AudioSourcePanel.tsx` own the decode
  and hand the run a **copy** — every audio worker detaches the buffer it is given, so
  `useAudioPick.take()` is `clip.audio.slice()` and `toPayload` copies by default. Neither pick hook
  takes an "on picked" callback; the parameter is gone, not merely unused. OUTPUT renders the
  frame/clip captured **inside** the run, never the input currently held.
- **A refresh restores the selection, not the session and not the load.** A Worker cannot outlive a
  page load, so `store/models.ts` persists the selected model and *only* that — with `partialize`,
  so a stale `autoResume` key from an older build cannot revive auto-resume. `model/cache.ts` still
  probes Cache Storage, but only to say "Load model (cached)": an informed click, never an absent
  one.
- **The progress bar reports the aggregate** (`model/progress.ts`): monotonic percent by bytes over
  all files, indeterminate until a size is known (and then `aria-valuenow` is omitted), warm-up as
  its own phase, and no ETA. Never render a raw per-file `progress_callback` payload — it restarts at
  zero for each of a model's 4–8 files.
- **Slot rules:** SELECT disabled while `loading`/`running`; LOAD is the only slot with a progress
  bar; the GENERATE trigger is `disabled={!ready || running || <no input>}` while the input sources
  above it are not gated at all; OUTPUT always renders (empty / running /
  result / error) so the page never jumps when a result lands.
- **Errors render in the slot that produced them** — load error in LOAD, decode error in RUN,
  inference error in OUTPUT. A failed inference must leave the page usable.
- Backend selection (`webgpu` → `wasm`) resolves once in the worker before `ready` and is fixed for
  that worker's life. No silent re-negotiation — it would make the timings the user reads meaningless.

**In-browser pretrained models (`src/audio/`, `src/vision/`) — Transformers.js / ONNX Runtime Web:**
- This is the carve-out from the raw-WebGPU rule above. Pretrained HF checkpoints (audio ASR / TTS /
  classification) run here via `@huggingface/transformers` (plus `kokoro-js` for TTS). Keep it out of
  `src/webgpu/` — the two runtimes never mix.
- **One worker per modality, not per task.** Discriminative tasks share the generic
  `pipeline.worker.ts` (task string travels in the `load` message). ASR keeps its own worker (it
  drives the real-time capture loop). `tts.worker.ts` owns the whole **text→audio** modality —
  Kokoro and MMS/SpeechT5 behind one `TtsSynthesizer` interface (it carried MusicGen too, until
  `/text-to-audio` was cut). Each engine (`asrEngine` / `pipelineEngine` / `ttsEngine`) is a pure message
  handler, unit-tested against a fake pipeline factory; the `*.worker.ts` file is a thin wrapper.
- Every engine owes three behaviours: **one model live at a time** (null the reference *first*, then
  dispose via `disposeQuietly`, so a failed teardown can't leave a stale model live); **warm-up on
  load** (one throwaway inference before posting `ready`, posting `{ status: "warmup" }`; never fail
  the load if it throws); and **never block the main thread**.
- **Precision is per backend, and ASR is a special case.** `loadOpts()` gives fp16 on WebGPU / q8 on
  WASM. ASR uses **`asrLoadOpts()`** instead, which keeps the decoder at **fp32 on WASM**: the
  quantized Whisper/Moonshine decoders cannot open a session on the ONNX Runtime bundled with
  `@huggingface/transformers` 4.2.0 (`qdq_actions.cc:137 … Missing required scale`). Do not "simplify"
  this back to a uniform q8 — it breaks the universal fallback. Re-test when ORT updates.
- **The backend probe and the size guardrail are shared and live in `src/model/`** (`backend.ts`,
  `size.ts`). They started under `audio/` and *moved* when vision arrived — never write a second copy.
- **Verify a model id against the Hub before shipping it.** Two catalogue entries once pointed at
  `onnx-community/*` repos that don't exist (401 → "Unauthorized access to file"). `just fe-e2e-models`
  (`e2e/specs/model-ids.spec.ts`, audio + vision) checks all of them in seconds — and checks that each
  vision entry publishes the dtype its backend asks for, since a repo with only an fp32 `model.onnx`
  resolves fine on the API and 404s at load.
- Every catalogue entry carries `params` (millions) driving the **size-before-load guardrail**
  (`model/size.ts` + `components/model/ModelPicker.tsx`): the picker quotes the download for both
  backends and warns past `LARGE_MODEL_BYTES`. Add measured `bytes` when the params estimate would
  mislead (ASR's fp32 decoder makes WASM ~3x the estimate).
- **ASR timestamps are take-relative.** The live loop re-transcribes only the tail 30 s, so the
  model's timestamps restart at 0 on a longer take; `useLiveAsr`'s `shiftChunks()` offsets them by
  the window start before the route renders `m:ss`. Don't render worker `chunks` unshifted.
- **Roadmaps are filtered by a two-part feasibility bar.** A task becomes a page only if it
  **runs client-side** *and* its **cheapest usable checkpoint is under ~500 MB** (measured off
  the Hub, never estimated). The size test is about the **floor, not the ceiling** — a cheap
  default plus a gated heavy option is fine; a page whose every entry is heavy is the failure.
- **"In the browser" ≠ "on the GPU".** Prefer WebGPU, but CPU-only is right when CPU is faster:
  `/vad` is pinned to WASM (Silero's LSTM/`If` ops have no WebGPU coverage, ~100x real time on
  CPU), and Tabular's decision trees are TypeScript in a Worker. A task needing a *server* is
  what fails the test.
- **Measure a download; never estimate it.** Five of six sizes in the NLP roadmap were wrong,
  one by 4x on the recommended default (`deberta-v3-base-zeroshot-v2.0`: quoted ~180 MB, really
  **738.6 MB** — one fp32 `model.onnx`, no q8). An official in-repo export is not automatically
  a quantized one, and for seq2seq sum `encoder_model` + `decoder_model_merged` only.
- **Gate anything heavy** — state the size and speed cost, download nothing until an explicit
  opt-in, assert zero Hub requests before the click in an E2E spec. But **a gate is not a
  substitute for a size that fits**: `/text-to-audio` did all of that in front of MusicGen and
  was cut anyway, because a 599 MB minimum was the *whole* page.
- **Audio-to-Audio (`src/audio/enhance/`) is one of two tasks with no Transformers.js path.** The
  DeepFilterNet3 export is the neural graph only (normalised ERB/spectral features in, mask + complex
  filter coefficients out), so it runs on **`onnxruntime-web` directly** and the STFT, ERB filterbank,
  feature normalisation, deep filtering and overlap-add are all ours. Four rules:
  - **48 kHz, not 16 kHz.** Native rate for DFN3, and the only audio route that isn't 16 kHz. Pass
    `SAMPLE_RATE` to `decodeToMono` / `recordMic`; a 16 kHz assumption leaking in from ASR throws
    away exactly the band the model repairs.
  - **Import ORT as `onnxruntime-web/webgpu`** — the same subpath `@huggingface/transformers` uses, so
    Vite emits one shared WASM asset. The bare entry adds a second 26 MB build. It is also listed in
    `optimizeDeps.include`, because discovering it inside a Worker mid-session forces a reload that
    resets a route mid-load.
  - **Validate `deepfilter-auxiliary.bin` on load and refuse to run on a mismatch** (`parseAux`). It is
    124 KB of untyped float32; the forward matrix is `[481,32]` and the inverse `[32,481]` — *different*
    orders, and a transposed read still looks like a valid matrix.
  - **Wrong DSP fails silently**, so it is pinned against the official implementation (libDF) via a
    captured fixture, not against our own expectations. The scaling constant in particular
    (`SPEC_SCALE = 2*hop/fft²`) is load-bearing: the unit-norm feature divides by `sqrt(state)` and is
    not level-invariant, so dropping it makes the network mask clean speech away. `just fe-e2e-enhance`
    measures a real SDR improvement end to end.
- **Voice Activity Detection (`src/audio/vad/`) is the other bare-ONNX task, and the only recurrent
  one.** Silero v5 scores one 32 ms frame at a time and returns a state tensor for the next call.
  Three rules:
  - **The window is 576 samples, not 512** — 64 samples of preceding context are prepended to each
    512-sample frame, as upstream's `OnnxWrapper.__call__` does. The graph's input dims are dynamic,
    so a bare 512 runs happily and returns scores that never cross a threshold (0.05 on speech that
    should read 0.9). This is the failure a mocked test cannot see.
  - **`state` and the context reset per clip**, not per session, or the previous take bleeds into the
    first frames of the next.
  - **Pinned to WASM deliberately.** 0.30 ms per frame on CPU is ~100x real time, a per-frame GPU
    dispatch would cost more than the work, and its LSTM/`If` ops aren't covered by ORT's WebGPU
    provider. The `@slow` spec asserts the backend so a later change can't loosen it silently.
  - Threshold → segments (`segments.ts`) is pure and runs on the main thread: dragging the threshold
    re-derives segments from the same scores, never re-running the model.
  - **Its second life is the live-ASR gate (#55), and the gate is *not* Silero.** `useLiveAsr`
    re-transcribed the last 30 s every 1.5 s tick, silence included, and Whisper answers room tone
    with "you". `audio/vad/liveGate.ts` skips a tick whose new audio holds no speech, using the
    energy baseline's arithmetic against the **window's** floor (10th-percentile frame + 12 dB),
    judging **only the audio since the last scored tick**. Judging the whole window stops skipping a
    second into a take, and judging the slice alone reads one sustained vowel as silence. Measured
    (`frontend/scripts/measure-live-asr-gate.mjs`, real Silero + real Whisper per tick): it skipped
    25 of the 28 silent ticks Silero skipped, and never a speech tick, so Silero's second model, LOAD
    and worker would buy three passes. It **fails open**: no floor under 3 s of take, a scoring error
    transcribes, and the final pass on Stop and `transcribeClip` are never gated. The page says
    when it is skipping, because a still transcript is otherwise a hang. `just fe-e2e-asr-live` is
    the only end-to-end guard: Chromium's fake mic plays silence → JFK → silence into a real Whisper.
- **Unit tests mock the network and ORT, so they cannot catch a broken model.** The `@slow` E2E
  specs (`e2e/specs/audio-models.spec.ts`, `e2e/specs/vision-models.spec.ts`) are the guard, and
  they must assert a **known answer to a known input** — "a result appeared" passes while a
  quantized model calls a tiger a snake. `e2e/specs/model-ids.spec.ts` is the seconds-long half.
  Shared page-object verbs live on `ModelPageObject`; a modality subclass adds only its own.
- Adding a task: catalogue entry → worker (reuse the generic one) → hook → route → `REAL_ROUTES`.
  See `docs/guides/adding-a-model.md` §8 (Transformers.js) or §9 (a bare ONNX graph — DFN3 is the
  reference, `src/audio/vad/` the smaller one to read first).

**Graph machine learning (`/graph`, `/link-prediction`, `/graph-classification`) — the opposite carve-out: no checkpoint at all.**

- A GNN is one sparse gather repeated a few times, so the model is **written as WGSL and trained in
  the tab**. `lib/cora.ts` + `lib/data/cora.bin`, `lib/graphLayout.ts`, `webgpu/gnn.ts` +
  `webgpu/gat.ts`, `webgpu/shaders/gnn_aggregate.wgsl` + `webgpu/gnnRuntime.ts`,
  `webgpu/graphSession.ts`. Full write-up in `docs/roadmaps/graph.md`.
- **Message passing is one scaled gather**, `out[i] = α_i Σ_{j ∈ N(i) ∪ {i}} β_j x[j]`; GCN /
  GraphSAGE / GIN are a choice of the two scale vectors. Three invariants that fail **silently**:
  the **self-loop is not stored** and is added by the kernel (storing it double-counts), the graph
  **must be symmetric** because that is what makes the backward pass's `Âᵀ` the same kernel with
  α and β swapped, and **project before you gather** (`Â(XW)`, never `(ÂX)W`). `lib/cora.test.ts`
  asserts the first two against the real committed binary.
- **GAT is not a scale vector.** Its coefficients are learned per *edge* from the features, so it
  goes through the `Propagator` seam and its gather deliberately does **not** use the shader —
  O(|E|·d) ≈ 0.2 ms beside a projection that already runs on the GPU. The page says which half runs
  where.
- **A wrong aggregation still produces a falling loss and a plausible accuracy curve.** The guards
  are a **finite-difference gradient check** per architecture (`webgpu/gnn.test.ts`) and a GPU-vs-CPU
  kernel cross-check (`e2e/specs/webgpu/graph.spec.ts`). The check must run at a **generic point**
  (zero-init biases put preactivations exactly on ReLU's kink) and must include a **dropout pass**
  (the masked input transpose is unreachable without one).
- **Cora is bundled sparse-encoded, 161 KB** (dense f32 would be 15.5 MB). Input dropout is worth
  several points and is affordable only via the nonzero pattern in both layouts. **The layout is the
  expensive part, not the model** — computed once in the worker, never recomputed on a
  hyperparameter change. Features never cross `postMessage`.
- **Oversmoothing needs a number, and the obvious one is wrong**: use similarity between *adjacent*
  nodes, not all pairs. **GIN's collapse is overflow, not oversmoothing** — `deadFraction` is
  reported separately so the page cannot conflate them.
- **Link prediction (`/link-prediction`) is the second page on this path, and its one bug fails
  *upward*.** Same Cora, same kernels, a decoder instead of a classifier
  (`score(u,v) = z_u · z_v` through a sigmoid) — but the supervision is on **edges**, so the
  held-out citations must leave the **graph**, not just the loss. An encoder still allowed to
  aggregate over an edge it is later scored on has already averaged the endpoints together and
  answers from memory: test AUC goes to ~0.99 and the page looks *better*. `lib/edgeSplit.ts` owns
  that, and three consequences are silent on their own — **both directed copies** go (the backward
  pass's `Âᵀ` needs symmetry), the **degrees are recomputed** (`archScales` builds `D^-1/2` from
  them, so a stale degree leaks the edge's existence into the normalisation), and an edge whose
  removal would **isolate** an endpoint is kept instead. Negatives are rejected against the **full**
  graph: a pair that is really a held-out citation is mislabelled, not negative.
- **The decoder's gradient is the half-right kind.** A pair scatters into **both** endpoints' rows;
  updating only one still produces a falling loss and a rising AUC. `linkPredictor.test.ts` pins it
  with finite differences over encoder *and* decoder, per architecture.
- **The metric is AUC (with AP beside it), and the E2E assertion is a band, not a floor** —
  above 0.85, below 0.985, because leakage is the failure and a floor would pass more comfortably
  *with* the bug (`just fe-e2e-link`).
- **Do not inherit a sibling page's hyperparameters.** `/graph` regularises hard for 140 labelled
  nodes; this page has ~4500 supervised edges and the same settings cost it 0.19 of AUC —
  measured 0.737 against 0.925 on the same split. Reuse that looks like a decision is often an
  inheritance; run it.
- **Graph classification (`/graph-classification`) completes the category, and its lesson is a
  *number*, not a kernel.** 1113 PROTEINS graphs, one label each. PROTEINS is 663/450, so a
  classifier that ignores the molecule scores **0.598** — and the class prior is the easiest
  thing in the dataset to learn, so that is precisely what a broken readout or a mis-built
  union produces. The **majority baseline is rendered beside every accuracy**, travels *inside*
  the metrics so the two can never come from different splits, and the E2E assertion is
  "above the baseline", not above chance (`just fe-e2e-graphcls`). A metric owes its null
  model on screen wherever one exists.
- **The whole dataset is one graph.** Batching graph classification is a block-diagonal
  **disjoint union** plus a node→graph vector — 43 471 nodes, smaller than the Cora matmul
  `/graph` already runs — so there is no mini-batching and no second code path. The bug a
  union can have is an edge leaking into the next graph's node range: two proteins share a
  neighbourhood, the model trains happily, nothing downstream notices. `lib/proteins.test.ts`
  asserts it directly, and `buildUnion` **checks** symmetry and self-loop-freedom per graph
  rather than assuming them.
- **The readout needs no parameters**, because mean pooling and a linear layer commute
  (`mean(W·h) = W·mean(h)`): read out the *logits* and §3.4's entire new arithmetic is one
  reduction and its adjoint. Sum and mean differ by the `1/n_g` that makes one size-invariant
  — invisible in a loss curve — so the finite-difference check runs over four architectures ×
  both modes, plus a model-free adjoint identity.
- **It is the only route in the repo that downloads a *dataset*** (2.06 MB from the Hub,
  cached in IndexedDB). A `curl -I` with no `Origin` header makes huggingface.co look like it
  refuses cross-origin reads; send the header and it echoes the caller's origin.
- **A gradient check does not pin a forward pass, and a canvas hides its geometry.** Two
  gaps worth knowing before writing the next kernel or the next visualization: GAT's
  finite-difference checks pass even if the softmax is normalised over the wrong set, so
  `gat.test.ts` asserts the property (every output is a convex combination of its closed
  neighbourhood) and calibrates it by zeroing the attention vectors, which must collapse the
  layer to an exact mean. And happy-dom gives a canvas **no 2D context and no
  `ResizeObserver`**, so a component test reaches only the guarded early-returns — pull the
  geometry out as a pure function (`GraphCanvas.layoutToPixels`) or it is untested. Doing that
  immediately surfaced a drawing centred and then shifted again by half the padding.
- **`e2e/specs/webgpu/` used to skip on every machine**: the fixture probed `navigator.gpu` from
  `about:blank`, an opaque origin and therefore not a secure context. It now probes a served origin,
  and the webgpu project passes `--enable-unsafe-swiftshader` so a runner with no `/dev/dri` still
  executes real WGSL.

**In-browser vision (`src/vision/`) — the second modality on the same path:**

- Same shape as `src/audio/`: one generic worker for every discriminative task (`vision.worker.ts`,
  task carried in the `load` message), a pure `engine.ts` owing the same three behaviours, thin task
  hooks over `useVisionPipeline`. Shipped: `/image-classification`, `/depth`, `/object-detection`,
  `/segmentation`, `/zero-shot-image-classification`, `/zero-shot-object-detection`,
  `/image-features`, `/mask-generation`, `/pose`, `/video-classification`,
  `/background-removal`, `/super-resolution`, `/image-to-3d` — fourteen of twenty. The rest stays
  on a server, with a reason per task — `docs/roadmaps/vision.md` §3.12.
- **The shared page pieces already exist — reuse them, do not re-copy.** `useImagePick` (file / drop
  / sample, and the one-object-URL-at-a-time rule), `useCameraFrames` (open → grab → `downscale` →
  one frame in flight), `components/vision/ImageSourcePanel` (the RUN slot's input surface) and
  `OverlayCanvas` (a canvas at source resolution, painted by a callback). `ImageSourcePanel` renders
  the *input* only: an overlay is a result, and results live in OUTPUT.
- **A `RawImage` does not survive `postMessage`** (class instance → methodless clone → the pipeline
  rejects it). Send `toPayload(image)` and rebuild with `fromPayload` in the worker. `toPayload`
  copies by default, because transferring the buffer blanks the preview the page is still showing;
  `{ copy: false }` is for a spent webcam frame.
- **Nor does a `Tensor`, and that one throws**: its `data`/`dims` are prototype getters over an
  internal ORT tensor, so structured clone refuses it (`#<_Tensor> could not be cloned`). Every
  result passes through `toCloneable` (`vision/serialize.ts`) before the engine posts it. Depth
  estimation is the task that hits it, and only a *real* load surfaces it.
- **Never resize or normalise for the model** — `AutoProcessor` reads the model's own
  `preprocessor_config.json`, and that file *is* the input contract. `downscale()` caps the *source*
  resolution (1280x720 costs ~4x 640x480) and is not preprocessing.
- **A quantized export can be wrong rather than merely worse.**
  `onnx-community/mobilenetv4_conv_small` at q8 calls a tiger "sidewinder, horned rattlesnake" (44%);
  at fp32 it says "tiger" (62%) — depthwise-separable convs are the classic int8 casualty. Pin
  precision per backend with `VisionModel.dtypes` (`{ wasm: "fp32" }`) and supply measured `bytes`.
  Assert a known label on a known image in the `@slow` spec (`just fe-e2e-vision`), and say in
  the comment whether the pin is a measurement or a precaution.
- **Never queue frames.** `useLiveFrames` grabs the next frame only when the previous result is back;
  `useCamera` owns teardown (a leaked `MediaStream` leaves the webcam light on).
- **Normalise a single-channel map before painting it** (`drawHeatmap`) — relative depth has no fixed
  scale, and without it the canvas is uniformly black or white. Say in the UI that the depths are
  *relative*, not metres; the direction of the ramp is read from the catalogue entry, because Depth
  Anything emits inverse depth (big = near) and a metric model emits metres (big = far).
  `DepthModel.metric` is that seam and no entry sets it — Depth Pro was cut at 1009 MB.
- **`percentage: false` on detection**, pinned in `useObjectDetector`. The default returns 0-1
  fractions and `drawBoxes` wants pixels; backwards, every box lands in the top-left corner. Boxes
  then need `scaleDetections` to map from the downscaled inference frame back onto the source.
- **`/zero-shot-image-classification` owns an engine instead of using a pipeline** (`src/vision/zeroshot/`):
  the CLIP/SigLIP towers are driven separately so label embeddings are encoded once and reused, which
  the pipeline cannot do. Splitting them means owning normalise/scale/softmax in `zeroshot/scoring.ts`
  — `exp(logit_scale)` and `logit_bias` are read from each checkpoint's weights, and a wrong value
  fails **silently** (scores stay in [0,1], ranking unchanged). Pinned by `just fe-e2e-zeroshot`,
  which compares against the full graph.
- **The zero-shot pipeline templates your prompts again.** Its default `hypothesis_template` is
  `"This is a photo of {}"`; pass `hypothesis_template: "{}"` when you template your own, and keep
  catalogue labels as bare nouns.
- **A threshold, an opacity or a class toggle re-derives; it never re-runs.** The model is asked once
  and the controls filter what it returned — the same pure-derivation trick `/vad` uses. `/pose` is
  the documented exception and says so on the page: filtering people *after* the fact would mean
  running the pose model on people already excluded, and that pass is the expensive half.
- **Four vision tasks own an engine rather than riding the generic worker**, always on the same
  criterion — it is not a plain `pipeline()` call. `vision/zeroshot/` (split towers, cached label
  embeddings), `vision/sam/` (two graphs, encode once / decode many), `vision/pose/`
  (two models live).
- **`/pose` is the single deliberate exception to "one model live at a time."** Its catalogue entry
  names both checkpoints and quotes the **combined** download. Two consequences: `model/progress.ts`
  is keyed on **repo + file** (both publish an `onnx/model_fp16.onnx`, and the second was
  overwriting the first — the bar reached 100% halfway through), and both models are disposed with
  `Promise.allSettled`, so a detector whose teardown throws does not skip the larger one.
- **`VisionModel.backends` is enforced, not merely declared.** `model/useBackendProbe.ts` answers
  "what would this load on" before anything downloads; `ModelPicker` disables a model the machine
  cannot run with the reason on the row. A `null` probe gates nothing.
- **`VisionModel.graphs` names the ONNX files an entry downloads** (default `["model"]`). CLIP as a
  feature extractor loads `vision_model.onnx`, SAM ships two graphs, the VLM entries three —
  `just fe-e2e-models` checks *those* files, since a check hard-coded to `model.onnx` looks at the
  wrong file and passes.
- **Two coordinate round-trips fail silently, and geometry is the only assertion that catches them.**
  SAM: a click is in CSS pixels while the canvas is sized to the source, so `OverlayCanvas`'s
  `onPick` converts — a mis-mapped point returns a plausible mask of whatever is there. Pose:
  `post_process_pose_estimation` scales the heatmap peak by the box's *size* and never adds its
  *origin*, so `vision/pose/pose.ts` does. The `@slow` specs assert a mask **coverage band** and the
  nose **above** the ankles.
- **`/video-classification` is a frame-level baseline and says so as a correctness requirement.**
  No real video transformer has an ONNX export; the limitation sits next to the result and an E2E
  spec asserts the copy.
- **Three routes cover *part* of a taxonomy slug, and each page says which part.**
  `/super-resolution` is `image-to-image`'s single-pass half (editing is diffusion);
  `/image-to-3d` is `image-to-3d`'s depth-to-cloud half (reconstruction is SD-derived). A route
  that quietly answers a smaller question than its name promises is the failure mode; the header
  sentence is the fix, and a test asserts it.
- **`/background-removal` added a Computer Vision row the Hub does not have** (Transformers.js
  invented the `background-removal` pipeline as a segmentation subclass), taking the category from
  19 rows to 20. It is also the only route whose blocking question was a **licence**:
  `briaai/RMBG-1.4` is Creative Commons **non-commercial** in an MIT repo, so Apache-2.0
  `Xenova/modnet` is the default and RMBG is offered with the restriction rendered beside the
  choice (`components/vision/LicenceNote.tsx`). Read the model card before writing the catalogue
  entry — it is the one thing that can invalidate a finished route.
- **Never threshold a matte.** `vision/matte.ts` blends (`src*a + bg*(1-a)`) and the PNG keeps its
  alpha; a hard threshold makes a matting model a segmenter with extra steps. Two traps behind it:
  `ImageSegmentationPipeline` takes an **argmax** branch whenever the processor exposes a
  `post_process_*_segmentation` method (both entries publish a plain `ImageFeatureExtractor`, so
  they escape it — check a third one's `preprocessor_config.json`), and **MODNet is a *portrait*
  matting model** which returns a near-empty matte rather than an error on anything else. The
  `@slow` spec measured 0.2% coverage on a car before `PORTRAIT_SAMPLES` existed.
- **Tiling is `/super-resolution`'s whole correctness surface, and it fails silently.**
  `vision/tile.ts` is pure so it can be pinned: normalising by *accumulated weight* makes the
  identity round-trip exact, the `+0.5` in the feather stops a zero-weight seam painting a black
  line, and only the top-left `scale x tile` region of a patch is read because
  `Swin2SRImageProcessor` pads up to a multiple of 8 and a padded patch drifts every later tile.
  A mis-assembled upscale is perfectly sharp — `just fe-e2e-superres` scores it by PSNR against a
  ground truth the spec constructs itself. A run is many inferences, so the page quotes tiles and
  seconds **before** the button and offers Stop; `useSuperRes.running` covers the whole sequence,
  because the pipeline's own inflight count drops to zero between tiles.
- **`/image-to-3d` is the one page where both runtimes appear, and they still do not mix.**
  Inference is `src/vision/`, the unprojection is pure arithmetic (`vision/pointCloud.ts`), the
  render pass is hand-written WGSL in `src/webgpu/` (`pointRenderer.ts` + `shaders/points.wgsl` —
  the repo's first *render* pipeline). They meet in the route as a `Float32Array`; neither module
  imports the other. Three things it settled: **inverse depth means a big value is *near***, so
  distance is its reciprocal and getting it backwards turns the scene inside out while still
  looking like a point cloud; **bounds are read back out of the float32 buffer**, not from the
  doubles that wrote them; and WebGPU's `point-list` is always one pixel, so points are
  **instanced quads** with depth testing. Vertex buffer once per inference, camera uniform once
  per frame. The focal length is an **assumption** — relative depth carries no intrinsics — and the
  page says so beside the slider. It degrades to the depth map plus an explanation when
  `detectWebGPU()` is not `ready`.
- **When you pin `dtypes`, say whether it is a measurement or a precaution.** They are different
  claims and only one is evidence. Both current pins are measurements now
  (`/image-classification`'s tiger, `/super-resolution`'s PSNR), but a precaution is fine to
  ship as long as it says so and names the spec that would settle it. Either way the entry
  then owes **measured** `bytes`.

**In-browser vision-language models (`src/multimodal/` — `/image-text-to-text`, `/visual-question-answering`, `/video-text-to-text`) — the third modality, the first streaming one, and three routes over one engine:**

- **There is no `image-text-to-text` pipeline in transformers.js 4.2.0.** `SUPPORTED_TASKS` has 25
  entries and that is not one, so the worker drives `AutoModelForImageTextToText` + `AutoProcessor`
  directly. This is the **third** page planned around a pipeline that could not carry it (MusicGen
  needed `MusicgenForConditionalGeneration`; Florence-2 needed `Florence2ForConditionalGeneration`
  because `image-to-text` resolves via `AutoModelForVision2Seq`, whose registry has no `florence2`).
  **Check `SUPPORTED_TASKS` before planning around a pipeline.** Full write-up in
  `docs/roadmaps/multimodal.md`.
- **`q4f16` via `vlmLoadOpts()`, never a literal in a worker** — `asrLoadOpts` is the precedent.
  `loadOpts()`'s fp16 is 514 MB for SmolVLM-256M against 189 MB at q4f16. `Dtype` gained `q4f16`/`q4`
  and `BYTES_PER_PARAM` gained entries for both: a widened `Dtype` without them renders **"NaN MB"**
  on a real page with nothing failing on the way there.
- **A q4f16 size estimate is wrong, and worse the smaller the model is.** SmolVLM-256M's
  `embed_tokens_q4f16.onnx` is 56.8 MB — the *same size as its fp16 build*, because the embedding
  table is not 4-bit quantized at all, which is 30% of the download. Every VLM entry carries
  **measured `bytes`**, and `just fe-e2e-models` re-checks them against the Hub. Two related traps:
  Qwen3-VL keeps its weights in external `.onnx_data` files (summing only the `.onnx` stubs measures
  a 1373 MB model at 1.2 **MB**), and the roadmap's Qwen2-VL-2B is 2668 MB at q4f16, not ~1.1 GB.
- **`ModelResponse<TResult, TPartial = never>` gained a `partial` variant** — progress *inside* one
  run, correlated to the request id. Machine A stays `ready`, `running` stays an inflight count, and
  a partial whose request already settled is **dropped** so a late chunk cannot repaint a finished
  answer. The default generic is what made it free: the arm is uninhabited for every non-streaming
  worker, so no existing engine, switch or test changed. NLP text-generation needs the same thing,
  which is why it is in the shared envelope rather than a private protocol.
- **`apply_chat_template` is not decoration, and getting it wrong has no error attached.** Each
  checkpoint has its own image placeholder and turn markers; a hand-built prompt produces a fluent,
  confident sentence that does not answer the question. Three silent traps: `{ type: "image" }` is a
  **slot** filled positionally from the image list, `add_generation_prompt` is what makes the model
  *answer* rather than continue the question, and `generate` returns **prompt + answer** so the
  prompt's tokens must be sliced off before decoding.
- **512 is SmolVLM's own tile size, not a round number.** Its `preprocessor_config.json` has
  `do_image_splitting: true` with `max_image_size.longest_edge: 512`, so a 2048px input is cut into
  up to a 4x4 grid **plus a global view** — seventeen encodes for one question. Downscaling the
  source to 512 produces one tile: ~64 image tokens instead of over a thousand. §3.3's DocVQA page
  must set its **own** number (a document needs pixels), not inherit this one.
- **The encode gets its own state in OUTPUT.** The pause before the first token is seconds, and an
  unlabelled pause is indistinguishable from a hang. The question is held INPUT — typing it, tapping
  a preset and picking an image all run nothing; only GENERATE spends. The answer is labelled with
  the question it was **actually** asked, captured inside the run so editing the box afterwards
  cannot relabel a result on screen.
- **One VLM live at a time, no exception** — these are the largest downloads in the app and a leaked
  session ends the tab. Null the reference *first*, then dispose.
- **"Has a GPU" is not the gate — `shader-f16` is.** An adapter without it loads `q4f16` weights
  happily, reports `ready`, then fails on the **first operator** of every run (`Program Gather
  requires f16 but the device does not support it`) — the worst outcome available, because the
  download is already paid for. `supportsShaderF16()` is the real probe;
  `useBackendProbe({ requireShaderF16: true })` folds it into the answer so the picker disables the
  row *before* anything is fetched, and the page names the missing feature rather than saying
  "resolved to wasm" on a machine that plainly has a GPU.
- **Two of the repo's own documents disagreed about Qwen3-VL-2B**, and the ceiling won: 1373 MB is
  past `adding-a-task-page.md` §0's ~1 GB line and past `size.test.ts`'s budget, so it is absent and
  gets its own plan. SmolVLM-500M (358 MB) is the second rung.
- **`components/Markdown.tsx` silently drops every prop but `{children, className}`** — a
  `data-testid` passed to it never reaches the DOM (the deleted `/image-to-text` passed one that never
  resolved). Put the testid on a wrapper.
- **`just fe-e2e-vlm` is the only test that can catch a broken chat template** and it needs a real
  GPU — the models are WebGPU-only by catalogue declaration. It asserts a **known answer on a known
  image**; "some text appeared" would pass straight through the failure.
- **Three routes, one engine — the point and the hazard.** All three share one worker, one
  `engine.ts`, one `useVlm` and one `VlmRun` envelope; they are separate routes because the Hub has
  separate tags and a user looking for VQA does not click "Image Text to Text". The rule that keeps
  them from drifting into three catalogues and three hooks: **a change one page needs belongs in the
  shared hook, and the other two get it.** A reviewer should be able to diff two route files and see
  only the question-shaping difference.
- **`/visual-question-answering` downloads nothing new; its whole mechanism is
  `multimodal/prompt.ts`.** `composePrompt(question, { terse })` returns the exact string that will
  be sent *and* its cap — the question as typed at 128 tokens, or plus `Answer in one word.` at 16.
  The terse cap is **16, not 1**: the instruction is the mechanism and the cap is a backstop, and a
  model truncated mid-word would make the demonstration indistinguishable from the scissors. A
  question that already asks for brevity is **not instructed again** (ordering a small decoder twice
  makes it answer the instruction). The composed prompt is on screen **before** the click and labels
  the answer after it — rewriting a prompt silently is the `hypothesis_template` problem again. The
  toggle looks like a filter, which is why flipping it must run nothing.
- **`/video-text-to-text` is a frame sampler plus an image model and says so beside the result** —
  a correctness requirement, the same one `/video-classification` carries, asserted by an E2E spec.
  `SmolVLM2-256M-Video-Instruct`, 189.2 MB measured, `model_type: smolvlm` (4.2.0 defines it as a
  subclass of `idefics3`), in its own `VIDEO_VLM_MODELS` array — the pages share the worker and the
  type, not the list.
- **N images, not one, and the widening was strictly additive.** `VlmRun.image` → `VlmRun.images`,
  an **ordered list**, with the chat template's `{ type: "image" }` slots filled **positionally**;
  the count is derived from the list's own length at the call site rather than passed beside it. A
  single-image run is a one-element list, and `/image-text-to-text`'s route tests are what proved the
  shipped page unchanged.
- **Frames multiply the tile problem rather than adding to it.** A 640x360 frame is five tiles, so
  eight of them is forty encodes for one question. `MAX_FRAME_SIDE` is 512 — the model's own
  `video_sampling.video_size.longest_edge`, quoted rather than inherited from `MAX_INFERENCE_SIDE`.
  The frame count is the cost dial (64 image tokens each, attended over for every generated word),
  capped at **8**; the model's config allows 64, which is a number for a server.
- **Sampling is by count, not by rate, and it is shown.** `multimodal/frames.ts` samples the centre
  of each of N equal slices (0 is usually a black frame; `duration` is past the last decodable one).
  Deliberately *not* `vision/video.ts`'s `frameTimes`, which samples at fps because
  `/video-classification`'s frames are independent passes — here they share one prompt, so eight
  means eight whatever the clip's length. The decode is still `sampleVideo`: it grew a `times` option
  (a **function of the duration**, which only the decoder has read by then) rather than a second copy.
  The filmstrip in OUTPUT is the frames the model was actually given.
- **The reverse toggle is the one control on these pages that legitimately spends.** If the answer
  does not change, the model is describing a picture rather than reading a sequence — the usual
  result at this size, and the finding rather than the failure. It cannot re-derive, so flipping runs
  nothing and the next GENERATE is a real second inference, which the page says before the click. The
  `@slow` spec asserts the **re-run**, not a difference in the answer. Decoding is cached on
  **(clip, frame count)** and deliberately not on order; `useVideoPick` owns that and the
  one-object-URL rule.
- **`just fe-e2e-videovlm` is the only guard on the multi-image template**, as `fe-e2e-vlm` is for
  the single-image one: N frames out of step with N slots produces a fluent answer about the wrong
  pictures, with no error anywhere. Both need a real GPU with `shader-f16`.

**Three routes were built and then cut for size — read this before adding one:**

`/text-to-audio` (MusicGen: **599 MB** WASM / **1127 MB** WebGPU), `/image-to-text`
(Florence-2 544 MB, vit-gpt2 482 MB) and `/document-question-answering` (Donut:
411 MB WebGPU / 597 MB WASM) all shipped, ran correctly, and were removed. Each failed
the same test — `docs/guides/adding-a-task-page.md` §0 question 2: **every checkpoint
the task has is a several-hundred-megabyte download, with no lighter entry to fall back
on.** Two heavy *entries* went with them: Depth Pro (1009 MB) off `/depth` and SigLIP 2
(751 MB) off `/zero-shot-image-classification`.

- **A gate is not a substitute for a size that fits.** All three stated the cost,
  downloaded nothing until an explicit click, and had an E2E spec asserting zero Hub
  requests before it. They were cut anyway. Gate a heavy entry that sits *beside* light
  ones; do not gate a page into existence.
- **The route goes, and so does the row.** #59 removed every sidebar row with no page
  (these three and twelve more the roadmaps ruled out) along with the `/tasks/$slug`
  placeholder. `taskTaxonomy.ts` throws on a row with no route, and
  `taskTaxonomy.test.ts` asserts none of the 15 is listed. The reasons stay in the
  roadmaps.
- **Rewrite a mechanism rather than deleting it with its subject.** `isHeavy` was a Depth
  Pro id check and is now a size threshold (`HEAVY_MODEL_BYTES`), so `/depth`'s gate
  outlived the entry; `DepthModel.metric` stays unset for the same reason.

**Findings they paid for, kept because they outlive them:**

- **Any encoder-decoder whose decoder is quantized cannot open a WASM session** on the ORT
  bundled with 4.2.0 (`qdq_actions.cc:137 … Missing required scale`). ASR hit it first;
  **Donut proved it is not ASR-specific**. Pinned per entry via `dtypes`
  (`{ encoder_model: "q8", decoder_model_merged: "fp32" }`) at ~3x the download — the
  alternative is *no* CPU path. The note lives in `model/backend.ts` beside `asrLoadOpts`;
  generalise that function if a third family hits it. **Only a real browser load catches
  it** — `onnxruntime-node` loads the identical call fine.
- **Check `SUPPORTED_TASKS` before planning around a pipeline**, not after. Three pages
  needed a model class instead: MusicGen (`MusicgenForConditionalGeneration`), Florence-2
  (`Florence2ForConditionalGeneration` — `image-to-text` resolves via
  `AutoModelForVision2Seq`, no `florence2`), `/image-text-to-text` (no such task). Donut
  was the one that passed the check.
- **A pipeline can hardcode one model's prompt.** `DocumentQuestionAnsweringPipeline` bakes
  in `<s_docvqa><s_question>…</s_question><s_answer>`, so a second architecture would be
  prompted with tokens it has never seen — which is why DocVQA could never have had a
  lighter second entry.
- **Never resize for the model, in both directions.** Donut's processor is `do_resize` +
  `do_thumbnail` + `do_pad` at a fixed 2560x1920 and `thumbnail()` **never upscales**, so
  inference cost was constant and a smaller source was *padded*: the plan's resolution
  slider would have traded legibility for no speed. `AutoProcessor` reads the model's own
  config and that file *is* the input contract.
- **`components/Markdown.tsx` drops every prop but `{children, className}`** — put a
  `data-testid` on a wrapper.
- **OCR now has no page**, and **metric depth has no path** (ZoeDepth has no export).

**In-browser NLP (`src/text/` — `/text-classification`, `/token-classification`, `/zero-shot-classification`, `/fill-mask`, `/question-answering`, `/text-features`, `/sentence-similarity`, `/translation`, `/summarization`, `/text-generation`, `/text-ranking`) — the fourth modality, and the cheapest module in the app:**

- **There is no decode step, and that is the point.** No text equivalent of `audio/io.ts`
  or `vision/image.ts` exists: the input is already a string, so there is no
  preprocessing and no transport problem — a `RawImage` does not survive `postMessage`
  and a `Tensor` throws outright, while a string crosses as itself. That absence is why
  `/text-classification` establishes the module rather than a more impressive page. Same
  shape as the other three: one generic worker (`pipeline.worker.ts`, task in the `load`
  message), a pure `engine.ts` owing the same three behaviours, a `client.ts`, thin hooks
  over `useTextPipeline`. Add a task by adding its arm to `TextTask` and its warm-up args
  to `warmupArgs()` — a union arm with no caller is an untested branch.
- **`/question-answering` does not ride the generic worker, and the reason generalises.**
  The plan assumed `question-answering` returns `{ answer, score, start, end }` with
  character offsets because the task is in `SUPPORTED_TASKS` and the fields are in the
  types. It returns `{ answer, score }`: `start`/`end` are **optional and never
  populated**, past a literal `// TODO add start and end?` in the pipeline source, and
  `token-classification` has the same unwritten TODO. Transformers.js 4.2.0 has no
  `return_offsets_mapping` at all. **Check the fields a pipeline actually populates, not
  only that the task exists** — an optional field in a `.d.ts` is a claim about the type,
  not the runtime. Fourth page planned around a pipeline that could not carry it.
- **`text/offsets.ts` owns the alignment, and returns `null` rather than guessing.**
  `wordPieceOffsets` walks the pieces along the passage; any mismatch (`[UNK]`, a
  lowercasing tokenizer, an accent-stripping normaliser) ends the whole alignment and the
  page quotes the answer instead of marking it. A near-miss highlight reads as a styling
  bug. Safe for *cased* checkpoints (`do_lower_case: false`, `strip_accents: null`) — read
  the checkpoint's `tokenizer_config.json` before shipping an entry that highlights.
- **`context.indexOf(answer)` is wrong, not merely fragile.** The model answers
  `general-purpose compute shaders`; the tokenizer decodes the same ids as
  `general - purpose compute shaders`, which is not in the passage, so the search returns
  -1 — and a search takes the first occurrence anyway. `QaAnswer` keeps `text` (sliced)
  and `decoded` (the tokenizer's) separate so the difference is asserted.
- **`qa/select.ts` transcribes the pipeline's span choice rather than improving it** — same
  masking, same softmaxes, **no max answer length** (HF Python caps at 15; Transformers.js
  does not, and a cap moves the answer on exactly the unsure questions), CLS left in the
  denominator before its score is zeroed. Verified against the pipeline on nine pairs: same
  answer, same score to six decimals.
- **The model cannot abstain and the page states it as a requirement.** SQuAD 1.1 always
  answers; the squad2 checkpoints have no ONNX export, so it is unavailable rather than
  unshipped. The note is in OUTPUT's *description*, not beside the result, so it precedes
  the first answer, and is keyed off `QaModel.canAbstain`. It ships with its demonstration:
  "Who won the 1998 World Cup?" against the Eiffel passage answers "Gustave Eiffel" at
  **0.94** — the lesson is the confidence, not the wrongness. `just fe-e2e-qa` asserts a
  **character range**, not a string.
- **Every entry carries measured `bytes` for both backends**, stricter than vision's
  "measure where an estimate would mislead", and a finding rather than a preference: the
  NLP roadmap's size tables were all `q8` figures while `loadOpts()` asks for **fp16 on
  WebGPU**. Roughly double, all the way down the category — it moves several entries
  across `LARGE_MODEL_BYTES` and Summarization's floor from 283.9 MB to 563.6 MB, over
  the feasibility bar. `just fe-e2e-models` re-checks the quoted numbers against the Hub.
- **`q4` is not a lever for an encoder**: `model_q4.onnx` measures *larger* than
  `model_quantized.onnx` on every encoder tried. 4-bit is a decoder format.
- **No `textLoadOpts()`, deliberately** — the `asrLoadOpts`/`vlmLoadOpts` precedent is for
  a family-wide decision and the measurements do not support one. Pins go per entry in
  `dtypes`, each saying whether it is a **measurement or a precaution**.
- **A base model is not a classifier, and it fails silently.**
  `onnx-community/ModernBERT-base-ONNX` was cut from the catalogue against the roadmap's
  own table: no trained head means `LABEL_0`/`LABEL_1` from random weights — confident,
  fluent, meaningless. Read what a checkpoint was fine-tuned *for* before writing its
  entry.
- **`ScoreList` refuses to render a single row.** A classifier's argmax is its least
  informative output — "POSITIVE" looks identical at 0.99 and at 0.51 — so callers pass
  the full label set and a near-tie is stated in words.
- **`SpanOverlay` + `highlight()`: slice the original string by character offset, never
  rebuild from tokens**, or the highlight lands a character off and reads as a styling
  problem. Pinned by asserting the slices concatenate to the input exactly. Overlapping
  spans are **reported, not interleaved**, and every span carries its **type as visible
  text, not colour alone** — the four validated `--entity-*` hues sit in the colour-vision
  band that is legal only with a secondary encoding, and no 5-hue subset passes, which is
  why MISC and DATE share a slot (different models, never on screen together).
- **`aggregation_strategy: "simple"` is pinned in the engine** (`pinnedArgs()`), not
  passed by the hook: without it `token-classification` returns one result per subword
  token and paints three highlights across "Wellington" — a rendering bug rather than an
  error, one forgetful call site away at every future caller.
- **Transformers.js 4.2.0 returns no character offsets, and the types say otherwise.**
  `token-classification` hands back `entity_group`/`score`/`word` and nothing else — it
  ships with the work unwritten (`// TODO add start and end?`) and declares `start`/`end`
  **optional**, so `result.start` type-checks and is `undefined` at runtime. Every span is
  then dropped as invalid and the page renders the user's text with nothing marked, which
  is indistinguishable from a model that found nothing. It passed the unit suite (the mock
  supplied offsets the real pipeline never produces) and the mocked E2E run (which loads no
  bytes); **only `just fe-e2e-text` caught it.** `locateEntities()` recovers them by walking
  the source forward — forward rather than `indexOf` from zero, or a name said twice marks
  the first occurrence twice; with whitespace made flexible on the retry, because WordPiece
  decodes `Jones-Smith` as `Jones - Smith`; and merging *contiguous* same-label spans,
  because `aggregation_strategy: "simple"` returns "Priya Raman" as `P` + `##riya Raman`.
  Spans separated by whitespace are **not** merged — that would join "Berlin Munich" into
  one LOC. An entity that cannot be placed is reported on screen, never dropped quietly.
- **`/token-classification` is where "in your browser" stops being a performance claim**:
  redacting a document you may not upload is a real reason to want the model here.
  Redaction is a pure derivation over spans in hand, so it runs nothing.
- **Nothing here is debounced.** The roadmap wants live classification on a 200–300 ms
  pause; the page-pattern rule wins. Typing is INPUT, only GENERATE spends — a debounced
  auto-run is the five-samples-five-inferences failure with a timer in front of it.
- **The head-to-head is a second LOAD, not a toggle**, and the samples are chosen so the
  three models **disagree**. `just fe-e2e-text` asserts a known label on a known sentence
  and pins the comparison *structurally* (SST-2 has two classes, FinBERT three) — asserting
  the rankings differ would pin a property neither model promises.
- **`/zero-shot-classification`: N labels cost N forward passes.** The NLI pipeline is a
  `for` loop over the hypotheses with `await this.model(inputs)` inside it — no batching
  anywhere — so the pass count sits beside GENERATE, **derived from the label list as it
  is edited** (`text/zeroShot.ts`). Labels are bare nouns, deduped case-insensitively: a
  repeated label is a second forward pass returning the same logits.
- **The hypothesis template is INPUT — on screen, editable, and sent explicitly.** The
  pipeline applies `"This example is {}."` unless told otherwise, so a page that templates
  silently compares a prompt the user cannot read (the `/zero-shot-image-classification`
  finding). A template **without `{}` is refused**: every label would compose to the same
  hypothesis, get the same logits, and rank arbitrarily — with nothing throwing.
- **`multi_label` changes the arithmetic and cannot re-derive**, so flipping it runs
  nothing and the next GENERATE is a real second inference. **One label is always scored
  independently** (`softmaxEach = multi_label || labels.length === 1`) whatever the toggle
  says, and the page states that rather than rendering a lone 1.00 as certainty.
- **An NLI head that does not declare `entailment` is scored on the wrong logit**: the
  pipeline looks the index up by name and falls back to `2` with a console warning, and
  the right index is 1 for DeBERTa-xsmall, 0 for MobileBERT and DistilBERT, 2 for BART.
  The result is a confident, wrongly-ordered list, so `just fe-e2e-models` checks the
  mapping on the Hub.
- **`isHeavyDownload` lives in `model/size.ts`** — `/depth`'s gate *moved* rather than
  being copied, and is still a **size predicate, never a model id**. BART-large-MNLI is
  816 MB on WebGPU (the roadmap's 411 MB is its q8 size) and gets the second opt-in; a
  page whose floor is a 26 MB model may ship it, because §0's bar is about the floor.
- **`just fe-e2e-zeroshot-text` is the only guard on the template**: a known ranking on a
  known sentence, then the same premise under a bare `{}` asserting the **scores move**.
  Identical numbers under two templates is exactly what a page letting the pipeline apply
  its own default looks like.
- **`/fill-mask`: never write `[MASK]` in code.** Four entries across **three tokenizer
  families**, so the hazard is one click away rather than theoretical. `text/mask.ts` takes
  the token as an argument everywhere, `FillMaskModel.maskToken` carries it as catalogue
  data (shown and inserted *before* the download), `MASK_TOKENS` is derived from the
  entries, and the engine reconciles what the page sent against the **loaded tokenizer's
  own** `mask_token` — so a drifted entry is a note on screen, not a failed run.
  `just fe-e2e-models` reads each repo's `tokenizer_config.json` and fails on a mismatch.
- **Measure a failure mode before designing around it.** The plan expected a hard-coded
  `[MASK]` on RoBERTa to return fluent wrong predictions; it **throws**
  (`Mask token (<mask>) not found in text.`). The silent failure is a *second* mask: the
  pipeline `findIndex`es the ids, fills the first and drops the rest, so
  "The `[MASK]` of France is `[MASK]`." returns "the border of france is." The route
  refuses anything but exactly one, with the reason on the trigger.
- **A model change rewrites the mask already in the box, and says so** — the sentence is
  the part worth keeping, and the alternative to rewriting silently is saying nothing, not
  refusing. **Splice the user's string, never the pipeline's `sequence`** (a decode: an
  uncased model returns "the capital of france is paris."), and trim the word-initial
  space byte-level BPE leaves on ` Paris`.
- **Bias probing is evidence about the corpus, not the world**, and the framing travels
  inside the result: three paired prompts differing by one word, one batched GENERATE,
  columns side by side under the prompts that produced them.
- **`just fe-e2e-fillmask` asserts *paris* on BERT and RoBERTa — never DistilBERT**, which
  genuinely does not know it (at fp32 it is worse: marseille, nantes, toulouse). **The
  RoBERTa half is the test**: the same question through a different tokenizer.
- **Embeddings ship as two routes over one engine** (`/text-features`, `/sentence-similarity`),
  and the pooling is **catalogue data, not a pinned constant**. The plan said to pin
  `{ pooling: "mean", normalize: true }` in the engine; only the second half is right.
  Which pooling a sentence embedding uses is part of how the checkpoint was trained —
  mean for all-MiniLM/all-mpnet/Nomic, **CLS** for BGE and gte-modernbert — and
  mean-pooling a CLS-trained model returns a vector of the right width that ranks
  plausibly and is wrong, with nothing failing. So `EmbedModel.pooling` carries it,
  `EmbedModel.upstream` names the repo whose `1_Pooling/config.json` is the authority
  (**the `Xenova/*` ONNX mirrors do not publish that file**, so it cannot be read at load
  time), and `just fe-e2e-models` checks the pair. `normalize: true` stays pinned in the
  engine, because every consumer compares by cosine.
- **The collapse is the failure, so the assertion is a spread.** Without pooling and
  normalisation every similarity lands in a narrow band near 0.9 and each pair looks
  alike — a page that appears to work. "The paraphrase scores above 0.5" passes
  comfortably on exactly those vectors, so `just fe-e2e-embed` asserts the **gap** between
  a paraphrase and an unrelated pair. A missing `pooling` now also fails loudly one layer
  down: `toVector` throws on an unpooled `[1, T, D]` hidden state rather than taking row 0,
  which is a real vector that would rank.
- **Matryoshka truncation is a *measurement*, because four of the five entries are not
  MRL-trained.** So `truncate()` returns `kept` — the fraction of the vector's length the
  prefix held, which is exactly the factor a *missing* renormalisation would scale every
  similarity by — and the pages report it instead of claiming the cut was free.
  `nomic-embed-text-v1.5` is there so the genuine MRL case is one click away, and it is
  the entry that needs a **task prefix**: `prefixes` is named by use (`symmetric`/`query`/
  `document`) so a page cannot pick the wrong one, and the composed string is on screen
  before the click. Truncation re-derives and spends nothing, like `/vad`'s threshold.
- **Cache embeddings by the exact string, never by a hash.** A collision serves another
  sentence's vector with nothing failing — a confident wrong number on a similarity page —
  and the strings are the user's own input in one tab, so there is nothing to save. Keyed
  on the **composed** string, because the same sentence as a query and as a document is two
  different vectors. A model change clears it, asserted directly.
- **`feature-extraction` is the first text task whose result is a `Tensor`**, so
  `vision/serialize.ts` and `vision/similarity.ts` **moved** to `model/` rather than being
  copied (the `backend.ts`/`size.ts` move out of `audio/`, again): a `Tensor` is a
  Transformers.js fact and a unit vector has no modality. The text engine now flattens
  every result through `model/serialize.ts` exactly as vision's does — a `Tensor` does not
  arrive stripped of its methods, it refuses to be cloned at all.

- **Translation is one pair at a time, and a pair is a model.** There is no language
  argument in the task: a Marian checkpoint carries its own direction and `tr(text)` takes
  nothing else. So the direction control is a *model selector* in SELECT, switching it is
  another ~209 MB download, and `useTranslate` takes no language at all — a hook that
  accepted `{ from, to }` and dropped them would look like it worked, because the model
  keeps translating the way it was built. `just fe-e2e-translate` asserts the **reverse
  pair on the same page**, which is the only thing that catches a control that changed the
  label without changing the checkpoint.
- **A quantized seq2seq decoder cannot open a WASM session, on any family.** Marian and
  BART are the third and fourth to hit `qdq_actions.cc:137 … Missing required scale` after
  Whisper and Donut, so the spec is now **`SEQ2SEQ_WASM_DTYPES`** in `model/backend.ts` —
  `asrLoadOpts` is expressed in terms of it and every seq2seq entry references it, rather
  than the literal being copied a fifth time. The encoder quantizes fine; only the decoder
  pays full precision. It costs Marian 2.7x (101 MB → 271 MB) and it costs DistilBART its
  **entire CPU path**, because there the fallback is 742.8 MB. Only a real in-browser load
  catches it: the unit suite mocks the runtime, the mocked E2E run loads no bytes,
  `fe-e2e-models` confirms the files exist, and the identical call loads under
  `onnxruntime-node`.
- **`/translation`'s `LARGE_MODEL_BYTES` inconsistency resolved itself.** The plan expected
  en↔de (199.6 MiB fp16) to slip under the warning while en→es (213.1 MiB) crossed it. With
  the WASM pin the CPU download is 271–289 MB for every pair and `sizeEstimate` keys `large`
  off the **bigger** of the two, so every pair warns consistently. The inconsistency was an
  artefact of a WASM path that does not exist — worth remembering before writing prose to
  explain a threshold.
- **NLLB is 1.76 GB, not the 894.6 MB the roadmap quotes** — that is its q8 figure, and a
  seq2seq's q8 is unreachable on WASM and not what `loadOpts()` asks for on WebGPU. So
  `/translation` states the trade-off **per pair** (one specialist ≈ an eighth of one NLLB)
  rather than summing its catalogue, which comes to 1.6 GB and reads as an argument against
  the design.
- **`/summarization` survived its Phase 0 gate by exactly one configuration**, and the pin
  is what keeps the page alive rather than a preference: `distilbart-cnn-6-6` at
  `q8`/WebGPU is 283.9 MB and opens; fp16 is 563.6 MB, q8-on-WASM does not open, and the
  fp32-decoder fallback is 742.8 MB. Un-pinning `dtypes.webgpu` takes the page over the
  size bar silently, so a test asserts it. The **latency** half of Phase 0 is still open —
  the measurement box had only SwiftShader, whose 83 s per summary says nothing about
  hardware — so `just fe-e2e-summarize` logs the figure where there is a GPU.
- **A page needs a floor, so `/summarization` opens with `Xenova/t5-small`** (154 MB
  WebGPU / 202 MB WASM, both verified), which the plan did not consider. DistilBART is
  GPU-only by declaration. T5-small is a *much* weaker summarizer and on this page that is
  a feature: the subject is the lead-3 baseline, and a model that visibly loses to three
  sentences of the article makes the lesson concrete.
- **The lead-3 baseline is the OUTPUT slot's empty state.** It needs no model, so it is on
  screen before anything downloads, already saying what the model will be measured
  against — which keeps `output-empty` present for the four-slot contract *and* gives
  Phase 1 its "rendered from idle". `text/lead3.ts` returns offsets and **slices**, never a
  rebuild: joining split pieces loses whichever whitespace the split consumed, so the
  baseline would quietly differ from the article it claims to quote. Its splitter gets
  "Dr. Smith" wrong on purpose, and both the page and a test say so. The summary and the
  baseline are captured from the **same** article inside the run, so editing the box
  afterwards moves neither.
- **The faithfulness check borrows a model rather than adding one.** Scoring a summary
  sentence against the article *is* a one-label NLI call (`softmaxEach` is true when
  `labels.length === 1`), so it reuses `/zero-shot-classification`'s cheapest entry
  (27 MB on CPU) with its own opt-in and its own LOAD. **One pass per sentence**, and per
  sentence rather than once for the whole summary because an aggregate hides the single
  fabricated clause. It must pass `hypothesis_template: "{}"` — the third page to need
  that — and it states its own caveat: MNLI premises are single sentences, so an article is
  out of distribution and truncated at 512 tokens.

- **`/text-generation` is the decoding strategies made interactive, not a chatbot** — and
  it is the payoff for #30 putting `partial` in the **shared** `ModelResponse` envelope.
  Streaming needed nothing the envelope did not have: `partial` carries the text so far
  against the request id, Machine A stays `ready`, `running` stays an inflight count, and a
  partial whose request already settled is dropped — all three already in
  `useModelWorker`, and already asserted in `useModelWorker.test.ts`, which is where the
  rule lives. `TextGenPartial` is deliberately **not** a stage union like the VLM's: a
  text-only decoder has no encode phase, so a stage would say nothing the arriving text
  does not. It gets its own worker (`textgen.worker.ts`) for the ASR reason — the task that
  owns a loop owns its worker.
- **The `qdq_actions.cc:137` bug is a property of the *export*, not of the architecture**,
  and GPT-2 is what proved it. Its q8 `decoder_model_merged` graph fails with
  `transformer.wte.weight_merged_0_scale` — the same error as Whisper, Donut, Marian and
  BART — and GPT-2 is **decoder-only**, so "any encoder-decoder whose decoder is quantized"
  was never the rule. Nor is it "tied embeddings": SmolLM2-360M has
  `tie_word_embeddings: true` and its `model_quantized.onnx` loads and generates on WASM
  fine (34 s, ~180 ms a token, measured). The older `Xenova/*` q8 builds fuse the embedding
  matmul into `MatMulNBits` with a merged scale the bundled provider cannot find; newer
  exports do not. **So: try q8, and if the session fails naming a `*_merged_0_scale`, pin
  the graph holding the embeddings to fp32 or find a newer export.** The fp32 fallback only
  exists for a *multi-graph* model — a decoder-only one has nothing to pin, which is why
  GPT-2 has no CPU path at all (its only unquantized build is 500 MB).
- **`model_file_name` does pass through `pipeline()`** — the file was found; the session is
  what failed. That half of #47's Phase 0 is settled and worth keeping: a repo whose only
  quantized build lives under a legacy `decoder_model_merged_*` name *is* reachable, via
  `MODEL_SESSION_CONFIG[DecoderOnly]`'s `{ model: options.model_file_name ?? 'model' }`.
- **SmolLM2-360M-Instruct is the default, against §3.8's own preference.** GPT-2 loops more
  readily and stays as the demonstration, but it measures 251 MB with no CPU path while
  SmolLM2 measures 273 MB genuinely quantized and runs on both. The roadmap's
  "128.3 MB at q4f16" was wrong three ways: `model_q4f16.onnx` is within 19 bytes of the
  fp16 build (`Conv1D` weights are skipped by the exporter), there is no
  `model_quantized.onnx` so a default `q8` 404s, and the 128.3 MB file is the legacy graph
  above.
- **`pickBackendForF16` closes a gap that had been luck, not design.** The picker asks
  "would this load on a GPU?" through `useBackendProbe({ requireShaderF16: true })`; the
  worker asked it with a plain `pickBackend()`. The two could not disagree while every
  `q4f16` entry declared `backends: ["webgpu"]` — the row was disabled, so the worker was
  never asked on a bad machine. The first entry with an f16 GPU path **and** a working CPU
  fallback breaks that: the row is legitimately enabled, and a plain `pickBackend()` then
  sends the user to an adapter that loads the weights, reports `ready` and fails on the
  first operator of every run. Use it wherever the resolved precision may be f16.
- **Every decoding control is INPUT and spends.** Temperature, `top_p`, `top_k`,
  greedy-vs-sampling and the repetition penalty cannot re-derive from a finished
  generation, so changing one runs nothing and the page says the next GENERATE is real.
  Under greedy the sampling knobs are **disabled and not sent at all** rather than sent and
  ignored: Transformers.js warns on a sampling parameter in a greedy run, and a warning the
  user cannot see is worse than an option that is visibly absent.
- **`just fe-e2e-textgen` asserts greedy run twice is byte-identical.** It is the only
  assertion that proves the decoding parameters reach the model — a page that dropped them
  would still generate, still read correctly, and still pass a known-continuation check —
  and it is the property the page depends on, since a repetition loop is attributable to
  greedy decoding only if greedy decoding is reproducible. The comparison test deliberately
  does **not** assert the two halves differ: low-temperature sampling can reproduce the
  greedy path, and asserting otherwise would pin a property the model does not promise.
- **`/playground` lost the Text Generation row and gained a Theory row of its own.** It is
  a WebGPU demo surface, not a task page, so it should not claim a task row — but
  re-pointing the row alone would have left it reachable only by URL, which is not what
  "stays reachable on its own terms" means. It is now **GPU Playground** under **Theory**,
  this repo's own non-Hub category, alongside the other hand-written WGSL surfaces;
  `categoryForPath("/playground")` is `"Theory"` and a test pins both halves.

- **`/text-ranking` runs all four retrieval stages client-side**, and two of them need no
  model: BM25 (`text/bm25.ts`) and reciprocal rank fusion (`text/rrf.ts`) are pure
  TypeScript, so `k1`, `b` and RRF's `k` re-score from a held index on the main thread and
  BM25 ranks before anything is downloaded. Only **embed corpus** (N passes, once) and
  **search** (one for the query plus one **per rerank candidate**) spend, and the page
  states each count before the click. A cross-encoder scores a query and a document
  *together*, so unlike an embedding it cannot be precomputed — which is the whole reason
  reranking is applied to a shortlist of 20 rather than to a corpus.
- **No new engine arm was needed for the cross-encoder.** A cross-encoder *is* a sequence
  classifier: the task is `text-classification` and the input is a `{ text, text_pair }`
  object, which `TextInput` already described. The plan budgeted a branch; there was
  nothing to add. Check the shape you already have before widening a union.
- **Two models live at once — `/pose`'s declared exception, with a new obligation.**
  `/pose` loads its pair inside one worker, so the repo-keyed progress table spans it.
  `/text-ranking` loads its pair in a **worker each**, so there are two tables and keying
  does not help: showing either bar fills to 100% and restarts, the same "100% halfway
  through" failure from the other direction. **`combineProgress`** sums the bytes against
  the catalogue entry's *measured combined size* — a constant, so the percent is monotonic
  by construction rather than by a stored clamp. Use it for any load spread over two
  workers. **The same split is why there is no `Promise.allSettled` teardown here**, and
  the plan asking for one was reading across from `/pose`: one worker owning two models
  can get a combined teardown wrong, so it needs the combinator. A worker each cannot —
  the engine rule ("one model live at a time") holds per worker unmodified, each engine
  disposes its single model with `disposeQuietly`, and `useModelWorker` terminates each
  worker independently, so a dispose that throws in one is structurally unable to reach
  the other. Read a borrowed bullet against the shape you actually built: `allSettled`
  stays right for `/pose` and is dead code here.
- **RRF does not have the property its name suggests.** "A document both lists rank second
  beats one first in one list and last in the other" is the intuitive reading and is false:
  `1/(k+r)` is convex, so by Jensen the extreme pair wins (at `k=60`, 0.032796 against
  0.032787). Tiny margin, fixed sign, and visible on a page showing four rank lists. RRF
  rewards being loved by one retriever over being liked by both.
- **At q8, a sentence's embedding depends on the batch it was embedded in** — and it
  matters enough to reorder near-ties. Measured on all-MiniLM with the same weights and the
  same text: the page's pattern (corpus as one batch, query alone) scores a decoy 0.4556
  and the right answer 0.4459; batching query and corpus together gives 0.4394 and 0.4538.
  **So choose an E2E sample against the page's own call pattern**, not an idealised offline
  one — the first version of `just fe-e2e-rank` was written the second way and failed on
  the page that shipped it. The counter-example stays in the catalogue, labelled, because a
  page that quietly dropped it would be claiming more than it measured.
- **`mixedbread-ai/mxbai-rerank-xsmall-v1` publishes no fp16 build**, so `loadOpts("webgpu")`
  asks for a file that 404s at load. Pinned to q8 on both backends — a **missing file, not
  a precision judgement**, a distinction that matters because a precision pin invites "try
  removing it".
- **The sample corpus is built so the stages disagree**, which is the only way a spec about
  four stages says anything about three of them: `just fe-e2e-rank` asserts that BM25 does
  **not** find the planted answer while the dense and reranked stages do. A corpus every
  stage ranks identically is satisfied by a page quietly rendering one list four times,
  which is this page's most plausible bug.

**Env vars:** Prefix with `VITE_`. Access via `import.meta.env.VITE_*`.

**In-browser tabular models (`src/tabular/` — `/tabular-classification`, `/tabular-regression`) — the fifth modality, and the one that inverts the question:**

Every other category asks whether the *weights* fit in a tab; here there are no weights at all —
the model is **fitted in the tab on the user's own CSV**, so the question is whether the *training*
fits. Nothing is downloaded, nothing is uploaded, and a reload loses the file by design. See
[`docs/roadmaps/tabular.md`](../docs/roadmaps/tabular.md).

- **The dataset is the memory budget, so there is no row type anywhere in the module.** One
  `Float32Array` per column, a `string[]` level table for a categorical one, and an explicit
  `Uint8Array` missing mask — never a sentinel, because `NaN` and `0` are both real values in
  real data and any sentinel silently becomes one of them on some file. The parser is ours
  rather than `papaparse`'s for exactly this reason: a general-purpose parser returns an array
  of row objects, which is the memory problem the module exists to avoid.
- **`Number("")` is `0`**, and that is the single most expensive coercion in JavaScript for a
  file parser: one empty cell in a numeric column becomes a real zero and shifts every mean,
  every split threshold and every coefficient that column touches, with nothing failing
  anywhere. A **ragged row is rejected with its line number**, never padded — a best-effort
  recovery fits a model on shifted columns, which trains happily and is wrong everywhere.
  Blank lines are skipped on a multi-column file and **kept as a missing value on a
  single-column one**, because there the two are the same characters and only the width
  decides.
- **Phase 0 was a *timing* measurement, not a size one, and it set the caps** (`limits.ts`
  carries the table). 20 columns, 2 classes, CPU-reference matmul: at 10 000 rows the whole
  ladder is ≤ 3 s; at 50 000 the worst case is 12 s; at 200 000 boosting at depth 6 is
  **51 s**. So `MAX_ROWS = 50_000`, boosting's depth caps at **6** and the forest's at 12, and
  **nothing was cut from the ladder**. Rows past the cap are **sampled evenly**, never
  truncated to a prefix: the first 50 000 rows of a file sorted by date is a different dataset,
  and saying "50 000 rows" about it would be true and misleading.
- **FIT is LOAD relabelled by the route, and the fit itself is a `run`.** Machine A is
  untouched and no page invents a `fitting` status. `load` hands typed arrays already in the
  tab to a worker in the same tab and spends nothing; the *fit* costs, so it is a request —
  which is what puts its metrics on `partial`, with `running` an inflight count and Machine A
  staying `ready`. The FIT button posts `load` and its `run` together and `fitEngine.ts`
  **serialises them with a chain** rather than trusting message order; `stop` jumps that queue,
  or it would be delivered after the fit it was meant to interrupt.
- **A fit's progress is determinate, and `model/progress.ts` is neither touched nor reused.**
  Its indeterminate mode is the obvious reach for a page with no bytes and is the wrong one:
  epochs, trees and rows are hyperparameters the user set a moment ago. The counter is
  route-owned and the engine **throttles it to ~20 posts a second** — `useModelWorker` sets
  React state from every `partial`, so a booster posting per tree would re-render a hundred
  times in eight seconds. (`useLinearTraining` rAF-batches for the same reason; batching one
  step earlier also skips the `postMessage`.)
- **Two buttons spend, one per band: FIT in slot 2, PREDICT in the RUN transport.** Choosing a
  sample, dropping a file, picking the target, toggling a feature and moving a hyperparameter
  are all *choices*. This is the page where §1.2 is easiest to break — "pick a target column
  and it fits" feels responsive and is the five-samples-five-inferences failure with a dropdown
  in front of it. **The threshold slider is the legitimate re-derivation**: it recomputes
  precision, recall and the whole confusion matrix from the held-out probabilities the fit
  already returned, on the main thread, with no worker message.
- **Every encoding decision is fitted on the training rows only** — the imputation mean, the
  standardiser's variance, the level tables — and `design.ts` takes the training indices
  explicitly so the rule is impossible to forget. Fitting them over the whole frame raises the
  held-out score and looks like a better page: `/link-prediction`'s leakage lesson in its
  cheapest form, and it fails *upward*.
- **Trees are TypeScript in a Worker with no GPU at all, and the page says why.** Recursive
  splitting is branch-heavy and does not vectorise; the linear and MLP rungs go through the
  same `MatmulFn` seam `webgpu/linearModel.ts` uses — which is **reused, not reimplemented**
  (softmax, cross-entropy and the SGD loop included). The engine reports the compute it
  *actually* used, so a silent CPU fallback cannot make the page's one sentence untrue.
- **The MLP ships because it loses.** Asserting "deep learning does not win on tabular data",
  or omitting the model and explaining why, proves nothing — so it is a genuine fit on the same
  split, and `just fe-e2e-tabular` asserts it comes in under the boosting model, because that
  claim is on screen. Measured on the bundled synthetic sample: baseline 0.556, logistic 0.611,
  forest **0.731**, boosting 0.700, MLP 0.631.
- **A sample every family gets right demonstrates nothing about any of them**, and is satisfied
  by a page that fits one model and draws it four times. Penguins (CC0) and wine (CC BY 4.0)
  are real and near-separable — the linear *floor* wins on both — so the third sample is
  **generated** (`scripts/make-tabular-samples.mjs`), built around an interaction no straight
  line can express, and labelled synthetic everywhere it appears. Every sample renders its
  licence.
- **Permutation importance has two silent failures.** Forgetting to **restore** a shuffled
  column poisons every column measured afterwards and still returns a complete, ordered,
  plausible ranking; and sharing one random stream across columns makes each shuffle depend on
  how many came before it, so the ranking moves when an unrelated feature is toggled off. It is
  grouped by the **source** column, not the design column — shuffling one indicator of a
  one-hot city produces an impossible row rather than a measurement.
- **Nothing is persisted and nothing is uploaded, and the claim is asserted rather than
  stated.** `lib/mnistCache.ts` and `lib/proteinsCache.ts` cache their dataset to IndexedDB and
  are right to — they cache a public benchmark; this would be caching someone's payroll. A
  reload loses the file, by design. **No route posts an `InferenceRun`** (`createInferenceRun`
  still has no caller anywhere in `src/`), and tests spy on `fetch`, `indexedDB.open` and
  `Storage.setItem` during a real fit.
- **The parse gets its own one-shot worker**, not a message on the fit worker, and the reason
  is the shared envelope: `ModelResponse`'s `ready` carries `{ model, backend }` and nothing
  else, so a parse riding Machine A could not hand the column list back — and the page needs
  the columns *before* it can offer a target.
- **The bundled CSVs are loaded by dynamic `import()`**, not static `?raw`. Three of them are
  ~97 KB of text no minifier can compress, and a static import puts every byte in the entry
  chunk — `npm run check:bundle` fails on exactly that. It works only because nothing imports
  them statically; one static importer anywhere and the dynamic import buys a microtask and
  nothing else.

- **`/tabular-regression` is the same worker, engine, hook and ladder — only the diagnostics
  differ**, and a reviewer should be able to diff the two route files and see exactly that. It
  is a second route rather than a branch for the `/visual-question-answering` reason: same
  engine, different question, separate Hub tags, and no shared diagnostics — residuals replace
  the confusion matrix and an interval replaces a threshold.
- **Ridge is a Cholesky *solve*, not an inverse, and that is the page's teaching point.**
  `XᵀX` and `Xᵀy` are `O(n·d²)` and `O(n·d)` in the row count and go to the GPU; the `d×d`
  factorisation is microseconds and stays on the CPU — dispatching a kernel to invert a matrix
  smaller than one workgroup is the trees lesson pointing the other way. And `λ > 0` is exactly
  what makes `XᵀX + λI` positive definite, which is what makes the factorisation legitimate:
  that is what the penalty buys, and it is why this is ridge rather than plain least squares.
  At `λ = 0` on a design with two identical columns the factorisation **cannot complete**, and
  the page says so — an inverse would have returned one of infinitely many coefficient vectors
  and looked entirely fine.
- **`transform.ts` owns the units so the route cannot mislabel them.** A fit on `log1p(y)`
  produces a smaller RMSE for the same reason a logarithm is smaller; reading it beside a raw
  fit's RMSE and concluding the transform helped is the mistake the toggle exists to
  demonstrate. So the comparable numbers are **always** the back-transformed ones in the
  target's own units, the log-space ones are a *separate* labelled field, and the page renders
  what it is handed. `forwardTarget` also refuses a target at or below −1 rather than emitting
  `NaN`s a gradient loop then propagates through every weight while the fit still "completes".
- **The log toggle spends, and the page says so before the click.** A fit on `log1p(y)` cannot
  be re-derived from a fit on `y`, so flipping it runs nothing and the next FIT is a real second
  fit — same class as `/video-text-to-text`'s reverse toggle and `/zero-shot-classification`'s
  `multi_label`.
- **A band of the wrong width looks entirely correct**, so the quantile route reports its
  **measured coverage** of the held-out rows and the E2E spec pins that to a range rather than
  asserting a band was drawn. The quantile lines are fitted independently and can cross; they
  are sorted per row, which changes no line's level and only relabels which is which where they
  had already crossed.
- **The residual plot is a main panel because the aggregate number hides the failure.** A model
  with a respectable R² and a funnel-shaped residual plot is systematically worse at one end,
  and no scalar on the page says so.
- **`REGRESSION_FAMILIES` is a separate list, not an `objective` flag on the classification
  four.** A depth that suits a Gini split is not automatically right for variance reduction, and
  the defaults here were measured on this page's own samples — `/link-prediction` paid 0.19 of
  AUC for the lesson that reuse which looks like a decision is often an inheritance.

**In-browser forecasting (`src/forecast/` — `/time-series-forecasting`) — the one route with no model, no download and no worker:**

Each of those is a decision rather than an omission. See
[`docs/roadmaps/tabular.md`](../docs/roadmaps/tabular.md) §3.3.

- **Both foundation forecasters are unavailable, and it is a missing *export*.** Neither
  `google/timesfm-2.0-500m-pytorch` nor `ibm-granite/granite-timeseries-patchtst` publishes ONNX
  weights (re-checked 2026-09-25 — the check is one API call each and a plan that says "checked"
  about someone else's repo owes a date). No amount of quantization reaches that, so it is
  `adding-a-task-page.md` §0 **question 1** the row fails, not question 2. It does not stop the
  page, because the baselines *are* the page.
- **There is no worker, and the page asserts that it still has none.** Naive is `last`, seasonal
  naive is `last season`, drift is a straight line through the first and last points, and a
  rolling backtest is a loop over slices — the whole page is O(points × windows) on a few
  thousand points. Wrapping that in a worker to look consistent would add a protocol, a mock and
  an asynchronous boundary with nothing to put across it. "No worker" is invisible when a
  refactor undoes it, so the E2E spec **counts `Worker` constructions** and the unit test stubs
  the constructor.
- **Three bands, and the fourth is explained where it would have been.** FIT is absent — nothing
  to download, nothing to fit — and `DeviceStatus` would be wrong too, since the page raises no
  GPU question. An unexplained gap reads as an oversight, and here the absence is the category's
  point. `slot-4` genuinely is not rendered and a test asserts it; model-page-pattern §7 carries
  the row, because four bands is the default precisely so that three is a decision someone wrote
  down.
- **The backtest must be rolling-origin, never k-fold, and the leakage fails *upward*.** Shuffled
  cross-validation on a time series trains on the future and scores the past — the
  `/link-prediction` lesson in its oldest form — and the metric *improves*. `noLeakage()` is a
  function rather than a comment, and the most valuable test in the module calls it on every
  window of every mode.
- **One split's number is shown next to the distribution of numbers**, and both come out of **one**
  backtest call. Two calls could differ in the season, the horizon or the method, and the gap the
  page draws would be attributed to the splitting. A page that showed only the spread would be
  correct and would not make the point; one that showed only the single number would be every
  other forecasting tutorial.
- **The single split *is* one of the windows** — the last rolling origin is the notebook split —
  so "the spread straddles it" is trivially true and useless as an assertion. `just
  fe-e2e-forecast` asserts the spread is **wide** (`max > 1.5 × min`), which is exactly what a
  backtest reusing one split's numbers for every window would fail. Measured on the airline
  sample: single 47.8 against a window range of 12.6–53.1.
- **MASE is the column to read, and its denominator is where it goes wrong.** It divides by the
  **in-sample** naive error, so 1.0 means "no better than repeating the last value". Scaled by the
  test window instead, or with a season of 1 where the metric is meant to be seasonal, it is still
  a small number near 1 and nothing looks broken. MAPE returns **null**, not `Infinity` and not an
  average over the non-zero rows — that average describes a different test set from every other
  number in the object.
- **The season length is a control, never detected.** Guessing the period and being wrong produces
  a confident, plausible forecast off by a phase, with no symptom. Same reason **gaps and irregular
  spacing are reported rather than interpolated**: a filled gap gives a seasonal forecast off by a
  phase and the error is then blamed on the method.
- **Drift is the mean per-step change, `(last − first)/(n − 1)`, not the regression slope.** The two
  agree exactly on a straight line — which is the series everyone checks a drift forecast against —
  so the wrong one survives review. `regressionSlope` is exported *only* so a test can assert drift
  is not it.
- **The implied frequency is the *modal* step.** A mean is dragged by one long gap; so is a median
  on a short series, where three monthly points with one month missing give diffs
  `[1 month, 2 months]` whose upper median is the gap itself — and the page then reports the
  regular interval as the anomaly.
- **The honesty note is a correctness requirement**, the third of its kind after
  `/video-classification`'s frame-level disclaimer and `/question-answering`'s cannot-abstain note:
  the page says it has no learned model, in OUTPUT's **empty state** so it is read before a forecast
  exists, and a test pins the copy.

- **A fitting page's test list is the standard one with three substitutions.** "Nothing
  downloads on mount" becomes **nothing fits on mount** (no `autoLoad` argument *and* neither
  `load` nor `fit` called); "choosing an input runs nothing" becomes **choosing a dataset, a
  target, a feature or a hyperparameter fits nothing**; and the cached-weights case has no
  analogue, so what replaces it is stronger — **spy on `fetch`, `indexedDB.open` and
  `Storage.setItem` across a real fit**, because the privacy claim is a behaviour and gets an
  assertion rather than a sentence. Plus one addition: assert the defaults are **swapped with
  the family**, not inherited.
- **A page with no worker owes an assertion that it still has none.** Stub `globalThis.Worker`
  in the unit test and count constructions in an init script in the spec. happy-dom ships no
  `Worker` at all, so the stub is what makes the assertion reachable *and* proves a hook
  reaching for one would have found something — `vi.spyOn(globalThis, "Worker")` throws
  "property is not defined" instead.
- **Assert a chart's option object, never its pixels.** Mock the lazy `EChart` wrapper, capture
  what it was handed, and check the parts that encode a decision: series order (ECharts draws a
  horizontal category axis bottom-up, so "most important at the top" means *ascending* data),
  colour by sign, whether a forecast is drawn only across the held-out region, whether a big
  cloud was thinned. **Mock `getCSSVar` to echo its token name** too — happy-dom resolves no CSS
  custom properties, so every colour comes back `""` and "positive and negative differ" is
  unassertable.
- **`<caption>` is a table's accessible *name*, not its description.** `toHaveAccessibleDescription`
  on a `<table>` whose only annotation is a caption fails; `toHaveAccessibleName` is the query.
- **`new RegExp(someCatalogueString)` is a trap in a catalogue test.** Licence strings contain
  brackets, so "CC0 1.0 (public domain…)" becomes a capture group and matches nothing. Match with
  a predicate against `textContent` instead.
- **Two renders in one test need an explicit `cleanup()`.** Rendering a second instance to compare
  two prop sets leaves both in the DOM, and the next `getByTestId` fails with "found multiple" —
  a failure that has nothing to do with what the test is about. `render(<div />)` does not unmount
  the first one.
- **MASE near 1.0 is a *one-step* property, and reading it otherwise is the mistake available on
  `/time-series-forecasting`.** The denominator is the in-sample **one-step** naive error by
  definition, so a multi-step forecast is scored against a one-step benchmark: on the bundled
  random walk a naive forecast measures ~1.0 one step out, 1.8 at four and ~3.0 at fourteen, with
  nothing wrong. The page's note is therefore **horizon-aware** — at 1 it says 1.0 is break-even,
  beyond it says 1.0 is not and to compare the methods against each other — and a test measures
  the ratio at three horizons and asserts it grows. When a number looks wrong, check whether the
  copy explaining it is what is wrong.

**In-browser discrete maths (`src/theory/` — `/discrete-maths`) — Theory's last row (#56), and one topic rather than a syllabus:** `(Aᵏ)[s][v]` counts the
walks of length k from s to v, the fact the three Graph ML pages stand on. A k-layer GCN
multiplies by `Âᵏ`, so node s hears only from the nodes where row s of that power is nonzero.
The page steps a BFS one layer per press and shows that row beside it. See
[`docs/standards/model-page-pattern.md`](../docs/standards/model-page-pattern.md) §7.

- **The claim is a theorem, and it is tested as one.** Row s of `(A + I)ᵏ` is nonzero
  *exactly* on the BFS ball of radius k. Without the self-loop, on a bipartite graph, it is
  nonzero exactly at the distances with k's parity, so at odd k the source cannot hear
  itself. That is why GCN adds `I` (`/graph`'s kernel adds it rather than storing it).
  `theory/walks.test.ts` proves both over every catalogue graph, every source and every k
  the page can show. The page's ✓/✗ is **computed** from the two halves, never narrated, so
  a bug in either one surfaces on screen.
- **Every reference is independent of the thing it checks.** BFS is checked against
  Floyd–Warshall, and walk counts against brute-force enumeration of walks. The
  `bipartite` flag is checked against "no closed walk of odd length", not against a BFS
  2-colouring. Petersen is pinned to its spectrum (`trace(Aᵏ) = 3ᵏ + 5 + 4(−2)ᵏ`), and the
  karate club to networkx: 78 edges, the full degree sequence, 45 triangles, diameter 5.
  **Zachary's data came from networkx's own matrix, not from memory.** The matrix's
  *weights* are asymmetric (22–33 is nonzero in one direction only); networkx adds an edge
  wherever either direction is nonzero, and so does `theory/graphs.ts`.
- **Three bands, no worker, and still a trigger.** Nothing to load (explained in
  `no-load-band`), microseconds of arithmetic, and a stubbed `Worker` in the route test.
  But **Step** is a real trigger: the frontier growing layer by layer is the lesson. So
  choosing a graph or a source runs nothing and *clears* the result, and the A / A + I
  switch sits in OUTPUT because it re-reads the k on screen.
- **Small graphs are SVG**, not the canvas `/graph` needs for 2708 animated dots. Each node
  is an element carrying `data-dist`/`data-walks`, so a spec names a node's distance
  instead of guessing at pixels. `just fe-e2e-discrete` asserts published answers: Petersen
  reaches all 10 nodes in 2 steps, and on C₈ one step of `A` leaves node 0 with 0 walks
  back to itself.

**In-browser reinforcement learning (`src/rl/` — `/rl`) — the first page whose subject is a loop the user watches:**

The sixth modality, and the first page whose subject is **a loop the user watches**: the
agent acts, the environment answers, and the Q-table's arrows turn around on screen while it
learns. No checkpoint, no download, nothing to dispose — the constraint that replaces model
size is the **environment**, which has to be written in TypeScript. See
[`docs/roadmaps/rl.md`](../docs/roadmaps/rl.md).

- **The CPU is the answer, and it was measured, not assumed.** The roadmap handed the page
  a `DeviceStatus` "as `/tensor` does". Phase 0 of #51 (`rl/limits.ts`,
  `just fe-e2e-rl-phase0`) measured a Q-learning step at ~15 M/s and a 4→128→2 policy
  forward at ~400 k/s on the CPU, against ~66/s through `runMatmul` — flat across a 16×
  width change, because at batch 1 the GPU cost *is* the round trip. So `src/rl/` touches no
  GPU, and **`/rl` is three bands** like `/time-series-forecasting`, explaining the absent
  one in `no-load-band`. A band a roadmap assigns is a hypothesis.
- **The loop must yield a *macrotask*, or Stop cannot arrive.** A CPU loop that only awaits
  resolved promises never lets the event loop deliver a message, so `cancel` would queue
  behind the run it was meant to interrupt. `webgpu/worker.ts` gets away without it because
  its awaits are real GPU work; `session.ts` yields through a `MessageChannel`
  (`setTimeout(0)` clamps to 4 ms). Cancel and live controls are handled synchronously on
  arrival, and a Stop that beats its own run is remembered.
- **Post render state on a wall-clock interval, never per step** — measured at **50×**
  (32 ms vs 1614 ms for the same 230 956-step run). `session.test.ts` counts posts against
  steps. The speed dial is a **simulation** dial, not a frame rate.
- **A transferred buffer is gone.** The first `session.ts` put the last progress post's
  Q-table in the result as well; that post had *transferred* it, so the result could not be
  cloned and every run failed on its last line — in a real browser only. The unit harness
  passed because it handed objects by reference. It now does what `postMessage` does
  (`structuredClone(m, { transfer })`), and fails four tests on the old code. **A worker
  test harness that does not clone cannot see a transfer bug.**
- **Transcribe the environment, never invent it.** `envs/gridWorld.ts` is Gymnasium's
  FrozenLake letter for letter — maps, LEFT/DOWN/RIGHT/UP order, walls, the 100/200 time
  limits, and the slip rule (intended direction or either **perpendicular**, a third each,
  **never backwards**). A plausible variant makes every published comparison wrong with
  nothing on screen to say so. `terminated` and `truncated` stay separate: a learner
  bootstraps through a time limit and not through a hole.
- **Value iteration is the reference; a rising curve is not evidence.** A wrong Bellman
  update still finds the goal on a 4×4 grid. `valueIteration.ts` solves the MDP exactly and
  the tests compare entry for entry — deterministic to 10⁻³, slippery to 0.02 under
  Robbins–Monro step sizes (a constant α leaves noise of order α, and a tolerance loose
  enough for that passes a wrong update). The page runs the same check on the table in hand.
- **The agent and the environment must not share a random stream.** Found by that check:
  seeded alike, each action draw and the next slip were the *same number*, the dynamics
  stopped matching the model, and Q-learning converged — confidently, with a rising curve —
  to values **4× too high**. `QLearningRun` seeds the agent with `seed ^ 0x51ed27`, and a
  test pins the failure.
- **Ties go to the first action (`np.argmax`), and the ε = 0 lesson depends on it.** A cold
  table's greedy action is LEFT, into the wall, forever. Random tie-breaking (Gymnasium's
  tutorial) explores by accident and hides the lesson. The same rule makes a small
  *constant* ε useless — 0 goals in 2000 episodes at ε = 0.2 — so ε **decays** by default.
- **Defaults are per (map, slipperiness), swapped with the environment.** α = 0.5 suits a
  deterministic grid and hurts a slippery one; the 8×8 needs ~20 000 episodes and one seed in
  three never finds its goal, which the page leaves visible.
- **Only Train spends; two controls steer a run in progress.** The speed dial and a live ε
  change the behaviour of the loop already running — not a re-run — and live in RUN, saying
  so. Everything in SELECT is a choice. The Q-table is also rendered **as text**
  (`policy-grid`, `data-state`/`data-action`) so a spec can name an arrow the canvas hides.
- **`/graph`'s trio is the precedent, not `useModelWorker`**: `session.ts` +
  `trainRlInWorker` + `useRlTraining` (worker on the first Train, never on mount; rAF-batched;
  a history of one entry per configuration). Learners plug in through `stepper.ts`, one
  environment step at a time, so the loop never learns which algorithm it holds.
- **CartPole is pinned to a trajectory Gymnasium generated, not to our expectations.** A
  sign error in the pole update trains happily — the agent learns whatever physics it is
  given — so `scripts/make-cartpole-fixture.py` runs Gymnasium itself and `cartPole.test.ts`
  matches it to 12 decimals. The constants were verified against `cartpole.py` too
  (half-length 0.5, the falling step still pays 1, 500 is a truncation).
- **REINFORCE and Actor-Critic are one gradient with two weights**, `−(1/T)Σ wₜ log π`:
  the return Gₜ, or a GAE(λ) advantage against a critic. Each learner is checked by finite
  differences of its own loss, and "an exact critic gives zero advantage" is asserted as a
  property. They plug in through `stepper.ts` — no new worker, hook or protocol; the hook
  only gained `startAll` for "Run both" (sequential, one seed, Stop ends the queue).
- **Each algorithm has its own measured defaults, and "Run both" keeps them.** At
  Actor-Critic's rate REINFORCE collapses (79 ± 56, one seed at 9); at its own it is
  258 ± 34 against Actor-Critic's 500 ± 1. Normalising REINFORCE's returns lifts it to
  428 ± 20 — so that switch is off by default and says what it does. The page and its test
  assert a **spread across seeds**, never a per-seed winner.
- **Read the model card before writing the sentence.** §3.5's prose names the alignment
  method SmolLM2-360M-Instruct's card states — SFT then **DPO**, not PPO-style RLHF.
- **A caveat in OUTPUT's description must not squeeze the result.** The §3.4/§3.5 notes sit
  there only while there is no result, then move below it; left in place they pushed the
  page's own controls under the card edge, which the E2E spec caught.
- **`/robotics` is a pair from two catalogues in two workers**, and the roadmap's teardown
  advice was wrong for it. §3.6 asked for "`/pose`'s treatment: one combined size, and
  `Promise.allSettled` on teardown". The size half is right — `vision/grounding.ts` builds
  the pair *from* the shipped OWLv2 and Depth Anything entries, summing their measured
  `bytes` and intersecting their `backends`, so nothing can drift. The teardown half is
  not: `/pose` holds both models in **one** worker; here each half rides its own hook and
  worker (`/text-ranking`'s shape), so a throwing dispose cannot reach the other, and
  `useGrounding.test.ts` asserts that rather than adding an `allSettled` that could never
  fire. Depth is **inverse** and relative — the page reports an ordering, sampled as a
  median over the box's centre, never metres. **OWLv2's q8 export does not open on WASM**
  (`Cast(13) … /class_head/Cast`), which also breaks `/zero-shot-object-detection`'s CPU
  path; `just fe-e2e-robotics` needs a `shader-f16` GPU.
- **A failure you ship needs a control that succeeds.** `/robotics`' behaviour-cloning entry
  trains the same network, budget and seed on demonstrations that go round an obstacle both
  ways (the policy averages them and collides, 5 seeds in 6) *and* one way (it reaches,
  6 of 6), and shows the verdicts side by side — the failure alone is indistinguishable
  from a bug in the page. The test pins it at the **action field** (heading 0–10° off the
  obstacle against 16–39°), not only the rollout. And **check the demonstrator before the
  learner**: the first scripted expert cut a corner and 3 of its 20 demonstrations
  collided. It is a zero-byte entry beside the grounding pair; the route branches on
  `kind` and each view owns its hooks, so choosing it mounts no grounding worker.
- **Testing this category has four fixed shapes.** (1) **Every learner goes through the
  session**, not only its own class: `session.test.ts` drives Q-learning, REINFORCE,
  Actor-Critic and cloning through one harness that `structuredClone`s with `transfer`, so a
  render state that reuses or re-references a transferred buffer fails in Vitest instead of
  in a browser. (2) **Compare against an exact or outside reference** — value iteration for
  the Q-table, a Gymnasium-generated trajectory for CartPole, finite differences for every
  gradient — never "the curve went up". (3) **A canvas test asserts its accessible name**
  (the angle, the outcome, the map); the painting is unreachable in happy-dom, so the
  geometry lives in pure `*Geometry.ts` modules with their own tests. (4) **The E2E specs
  train for real and are not `@slow`** (`fe-e2e-rl`, `fe-e2e-cloning` run in `just fe-e2e`):
  nothing downloads and a run is a second, so asserting a named arrow, a return *band* and
  a failure-beside-its-control costs nothing. See `docs/guides/e2e-testing.md`.

**Commands:**
- Dev server: `just fe-dev`
- Build: `just fe-build`
- Lint: `just fe-lint`
- Test: `just fe-test`
- Test UI: `just fe-test-ui`
- End-to-end: `just fe-e2e` (browsers: `just fe-e2e-install`; UI: `just fe-e2e-ui`)
- Real model loads: `just fe-e2e-slow` (minutes, needs network); ids only: `just fe-e2e-models`;
  speech enhancement only: `just fe-e2e-enhance`; voice activity detection only: `just fe-e2e-vad`; live-ASR silence gate: `just fe-e2e-asr-live`;
  vision only: `just fe-e2e-vision` (tens of minutes cold — one route at a time with
  `just fe-e2e-vision-one /pose`); zero-shot scoring parity: `just fe-e2e-zeroshot`;
  fill-mask across two tokenizers: `just fe-e2e-fillmask`;
  super-resolution vs bicubic by PSNR: `just fe-e2e-superres`; link prediction by AUC band:
  `just fe-e2e-link`; graph classification above its baseline: `just fe-e2e-graphcls`;
  text classification by a known label: `just fe-e2e-text`; zero-shot text by a known
  ranking *and* a template that provably reaches the model: `just fe-e2e-zeroshot-text`;
  extractive QA by a **character range** rather than a string: `just fe-e2e-qa`
- Install deps: `just fe-install`

---

## Task Runner (`justfile`)

All common tasks are defined in the root `justfile`. Use `just --list` to see all commands.

Key commands:
| Command | Description |
|---|---|
| `just up` | Start all Docker services |
| `just be-dev` | Run Django dev server locally (runs migrations first) |
| `just be-test` | Run backend test suite |
| `just be-test-cov` | Run backend tests with coverage |
| `just be-makemigrations` | Create new migrations |
| `just be-migrate` | Apply migrations |
| `just be-lint` / `just be-fmt` | Lint / format backend |
| `just fe-dev` | Run Vite dev server locally |
| `just fe-build` | Production build |
| `just fe-test` | Run frontend test suite |
| `just fe-test-ui` | Run frontend tests with Vitest UI |
| `just fe-e2e` | Run Playwright end-to-end tests (mocked API) |
| `just fe-e2e-full` | Run E2E tests against the real Django API |
| `just fe-e2e-vad` | Run the @slow voice-activity-detection specs (seconds) |
| `just fe-e2e-asr-live` | Run the @slow live-ASR silence-gate spec (fake mic, real Whisper, ~1 min) |
| `just fe-e2e-install` | Download the Playwright browsers (once) |
| `just fe-e2e-slow` | `@slow` specs: real model downloads + real ONNX sessions |
| `just fe-e2e-vision` | Run the @slow vision specs: real loads across all 14 routes (tens of minutes cold) |
| `just fe-e2e-superres` | Run the @slow super-resolution spec: Swin2SR vs a bicubic baseline, by PSNR |
| `just fe-e2e-vision-one <route>` | One @slow vision route at a time |
| `just fe-e2e-link` | @slow link prediction, pinned by an AUC **band** — leakage pushes it up, so a floor would pass with the bug |
| `just fe-e2e-discrete` | /discrete-maths: BFS and walk counts against published answers (seconds, not @slow) |
| `just fe-e2e-rl` | /rl: a real training run, pinned by a named arrow and 11-of-11 agreement with value iteration (seconds, not @slow) |
| `just fe-e2e-rl-phase0` | Re-measure RL Phase 0: CPU vs GPU steps/s and the per-step posting cost (logged, not asserted) |
| `just fe-e2e-robotics` | @slow /robotics: a real OWLv2 + Depth Anything load, pinned by geometry — the nearer car ranked nearer (needs a `shader-f16` GPU) |
| `just fe-e2e-cloning` | /robotics behaviour cloning: the both-ways policy collides and the one-way policy reaches, same seed, one page (seconds, not @slow) |
| `just fe-e2e-graphcls` | @slow graph classification, pinned **above its majority baseline**, not above chance |
| `just fe-e2e-models` | Check every model id (audio + vision) resolves on the HF Hub (seconds) |
| `just fe-e2e-static` | Build with `VITE_BACKEND=off` and run the mocked suite against the built bundle — what CI deploys |
| `just infra-test` | Unit-test `infra/`: IAM policies + wiring, the site stack under Pulumi mocks, the SPA rewrite and `/ingest` strip, the upload, smoke and `posthog-setup` scripts (stubbed), and `ci.yml`'s CD invariants |
| `just posthog-setup` | Once, locally, with the **personal** `phx_` key: create/configure the PostHog project and print the public `phc_` key (#60) |
| `just infra-bootstrap` | Apply the one-time CI identity (OIDC roles) — an admin, locally, never CI |
| `just infra-preview` / `just infra-up` | `pulumi preview --refresh` / `pulumi up` on the static site stack |
| `just deploy-frontend` | Build the static bundle, upload it in cache-safe order, smoke-test the live site |
| `just be-seed-e2e` | Create/reset the E2E test user (dev only) |
| `just be-startapp name` | Scaffold a new Django app |

---

## Monorepo Structure

```
/
├── backend/
│   ├── core/
│   │   ├── settings/          # base.py, dev.py, prod.py, test.py
│   │   ├── urls.py
│   │   └── wsgi.py
│   ├── apps/                  # Django apps (one per domain)
│   │   ├── accounts/          # CustomUser, JWT auth endpoints
│   │   │   ├── models.py
│   │   │   ├── serializers.py
│   │   │   ├── services.py
│   │   │   ├── views.py
│   │   │   ├── urls.py
│   │   │   └── migrations/
│   │   ├── pages/             # Health check and static page endpoints
│   │   └── registry/          # Model catalog (ModelCard) + run metadata (InferenceRun)
│   ├── conftest.py            # Root pytest fixtures
│   ├── tests/                 # Cross-cutting tests (the env-file layout, #61)
│   ├── manage.py
│   ├── pyproject.toml         # Dependencies (uv), pytest, ruff config
│   └── .envrc                 # direnv: venv + sources ../.env
├── frontend/
│   ├── src/
│   │   ├── api/               # Axios client, endpoint functions, queryKeys
│   │   ├── components/
│   │   │   ├── ui/            # shadcn/ui copy-paste components
│   │   │   └── charts/        # EChart wrapper (lazy-loaded)
│   │   ├── webgpu/            # Raw-WebGPU runtime (device, buffers, pipeline, worker, shaders/)
│   │   ├── audio/             # Pretrained audio models (Transformers.js; enhance/ + vad/ on bare ONNX)
│   │   ├── vision/            # Pretrained vision models (image I/O, canvas overlays, one worker)
│   │   ├── multimodal/        # Vision-language models (one streaming engine, three routes)
│   │   ├── text/              # Pretrained NLP models (one worker; qa/ owns its own engine)
│   │   ├── model/             # Shared task-page plumbing (backend probe, size, worker lifecycle)
│   │   ├── hooks/             # Custom hooks (business logic)
│   │   ├── lib/               # Shared utilities: cn(), date wrappers
│   │   ├── routes/            # TanStack Router file-based routes
│   │   ├── schemas/           # Zod validation schemas (one file per domain)
│   │   ├── store/             # Zustand stores (one file per concern)
│   │   ├── test/              # Vitest setup, MSW handlers, shared mock fixtures
│   │   ├── types/             # Shared TypeScript types from API contracts
│   │   └── main.tsx
│   ├── e2e/                   # Playwright end-to-end tests
│   │   ├── fixtures/          # base test object, mock API, WebGPU probe
│   │   ├── pages/             # page objects
│   │   └── specs/             # *.spec.ts (webgpu/ is its own project)
│   ├── vite.config.ts
│   ├── playwright.config.ts
│   └── package.json
├── docs/
│   ├── standards/             # Coding standards, style guides, conventions, API contracts
│   ├── guides/                # How-to guides, onboarding, local setup, deployment
│   ├── roadmaps/              # Per-category roadmaps, once the category has shipped code
│   └── explanations/          # Concept explanations, design rationale, background context
├── .env.example               # Dev config, ONE file for both halves (copy to .env)
├── .env.prod.example          # Production config (copy to .env.prod; --env-file)
├── justfile                   # Task runner (use `just --list`)
├── docker-compose.yml
└── README.md
```

---

## Docker & deployment

Two compose files, and they are not interchangeable:

| File | What it is |
|---|---|
| `docker-compose.yml` | **Development.** Bind-mounts source, runs the Vite dev server and `runserver`, throwaway credentials. Frontend on `5180` (HTTPS, self-signed), backend on `8006`. Never deploy it. |
| `docker-compose.prod.yml` | **Production.** Built images, no bind mounts, secrets from `.env.prod` (passed with `--env-file`; the root `.env` is development), and only Caddy publishes a port. |

Don't inline either file's contents into docs — read the file. An out-of-date
copy in prose is worse than no copy.

Images: `frontend/Dockerfile` is multi-stage (node build → nginx) and
`frontend/Dockerfile.dev` is the dev server; `backend/Dockerfile` is multi-stage
and runs gunicorn. The backend venv lives at **`/venv`, outside `/app`**, because
the dev compose bind-mounts over `/app`.

**The deployment is single-origin over HTTPS, and both halves are requirements,
not preferences:**

- `src/api/client.ts` ships an empty base URL, so the app calls `/api` on its own
  origin. The Vite proxy does that in dev; **nginx does it in production**
  (`frontend/docker/nginx.conf`). Without it the design inverts into cross-origin
  calls that fail on mixed content, CORS and Local Network Access.
- `navigator.gpu` only exists in a secure context. On plain HTTP every model page
  reports `unsupported` on hardware that works — indistinguishable from an old
  browser. Caddy terminates TLS and obtains certificates automatically.

Consequences worth knowing before changing any of it:

- **`SECURE_PROXY_SSL_HEADER` + `X-Forwarded-Proto` is a chain** (Caddy → nginx →
  Django). Break it and `/admin/` rejects every POST on CSRF, or
  `SECURE_SSL_REDIRECT` loops forever. The prod compose sets
  `SECURE_SSL_REDIRECT=False` because Caddy already redirects at the edge.
- **Migrations are opt-in** (`RUN_MIGRATIONS=1`), set on the `migrate` service
  only — replicas racing `migrate` on boot is a real failure mode.
- **WhiteNoise serves Django's static files** from inside the backend container,
  collected at build time. Without it `/admin/` renders unstyled at `DEBUG=False`.
- **nginx must serve `.wasm` as `application/wasm`** — ONNX Runtime's streaming
  compilation refuses anything else — and must keep `index.html` `no-cache` while
  `/assets/` is `immutable`, or a deploy strands browsers on chunk names that no
  longer exist.
- **Model weights never touch the server**; the browser fetches them from the HF
  CDN. Any CSP you add must not block it.

**The static frontend is a second deployment, not a replacement** (#57):
`frontend/dist` built with `VITE_BACKEND=off`, in a private S3 bucket behind
CloudFront at https://playground.benedictthekkel.com, infrastructure in Pulumi
(`infra/bootstrap`, `infra/site`), deployed by CI on every push to `main`.

- **`VITE_BACKEND=off` means no request to `/api`, asserted on the wire.** Read the
  flag only through `src/lib/features.ts` (`BACKEND_ENABLED`). On CloudFront a
  stray `/api` call does not fail — it is rewritten to `index.html` and answered
  200 — so a new `/api` caller must be gated, and `staticBuild.test.tsx` /
  `static-build.spec.ts` are what catch one that is not. Specs that need the
  backend UI are tagged `@api`, and specs that `load("/src/...")` are tagged
  `@devserver` (a build has no `/src/`); `E2E_STATIC=1` excludes both and serves the built
  bundle with `vite preview` on port 5181 (never a reused server).
- **The deployed bytes are the tested bytes.** CI's `frontend` job builds the
  `VITE_BACKEND=off` artifact; `e2e-static` tests it; `deploy` uploads it and never
  rebuilds.
- **AWS access is OIDC, trusted on the exact `sub`:** the deploy role on the
  `production` *environment*, the read-only preview role on `refs/heads/develop`.
  Neither role has any Route 53 grant: DNS is on Cloudflare, by hand (#73,
  deployment.md §10.3). ACM/CloudFront deletes need the `project=model-playground`
  tag. `infra/bootstrap/policies.test.ts` pins it. The GitHub OIDC provider is
  account-wide and looked up, never owned.
- **Files are uploaded by `scripts/deploy-frontend.sh`, never as Pulumi
  resources**: assets first, `.wasm` with an explicit `application/wasm`,
  `index.html` last, **never `--delete`** — superseded assets are tagged `stale`
  once and a lifecycle rule expires them 30 days later, so an open tab keeps its
  chunks. SPA deep links are a CloudFront Function, not a custom error response
  (that would mask a future `/api` origin's 404s). No CSP.
- **HTML is cached at the edge, never in the browser** (#68): every un-hashed
  switch-over file is `public, max-age=0, s-maxage=300, must-revalidate`. Plain
  `no-cache` makes CloudFront revalidate each HTML hit against the bucket in
  `ap-southeast-2` (a ~1.1 s response from Europe); a browser `max-age` strands
  a returning tab on the previous deploy. `infra/deploy-frontend.test.ts` and the
  smoke test fail on either half. See deployment.md §10.
- **The workflow does not cancel in-progress runs on `main`**, and `deploy` has
  its own non-cancelling concurrency group: cancelling mid-upload half-deploys.
- **A new `/api` caller fails `conventions.test.ts` by name.** Every module outside
  `src/api/` that imports from it is listed in `API_CALLERS` with the reason the
  static build never reaches it; gate a new one on `BACKEND_ENABLED` and add it
  with its reason. Nothing here is testable by deploying, so `ci.yml`'s CD half
  is under test (`infra/workflow.test.ts`) and both scripts run against stub
  `aws`/`curl` — see `docs/guides/deployment.md` §10.9.
- **Every indexable page has its own HTML file, and the edge serves it (#63–#65).**
  `src/seo/` (pure, relative imports — `vite.config.ts` runs it in Node) builds
  `SITE_PAGES` from the taxonomy, and `scripts/seoPages.ts` writes
  `dist/<route>/index.html` (own title, description, canonical, absolute
  `og:image`, JSON-LD, a static `<h1>` + links in `#root` that `createRoot`
  replaces), `sitemap.xml` and `robots.txt`. `spa-rewrite.js` carries a **copy**
  of the route list (`ROUTES`) — `src/seo/edgeRoutes.test.ts` fails by name when
  they differ — and 301s `/` → `/home`, trailing slashes and upper case, with
  an **absolute** `Location` (Search Console called a relative one a "Redirect
  error"). A new task needs a `description` in the taxonomy and a `ROUTES`
  line; a new non-indexable route needs an `APP_ROUTES` line and an
  `APP_ONLY_PATHS` entry, or it **404s** at the edge — any other path gets
  `/404.html`, uploaded with `status=404` metadata that the viewer-response
  function `object-status.js` turns into a real 404 (keyed on the object, not
  the URI). In the app, `useDocumentHead` keeps the head in step on client
  navigation and drops a served `noindex` on an indexable page. `vite preview`
  mirrors the edge (route→file, 404s) so the static E2E pass tests what ships.
  The Search Console TXT record at the zone apex (on Cloudflare) is **hand-made, not Pulumi** —
  deleting it un-verifies the property. See deployment.md §10.8c. The property is
  a **Domain** property, so its Pages report also lists the apex
  `benedictthekkel.com`, which this repo does not serve (it 301s to the
  `github.io` blog). Before fixing a "Redirect error", `curl` the live URL and
  check the crawl date against the deploy. "Discovered/Crawled – currently not
  indexed" are Google's decisions, not bugs (§10.8d).
- **Every task page carries its own words, in the app *and* the static HTML (#71).**
  `src/seo/copy/<route>.ts` holds a `tagline` (the header's first sentence),
  2–4 `about` paragraphs and the `aliases` people search with; `src/seo/titles.ts`
  holds the search `<title>` (≤ 51 characters plus the suffix — "Speech to Text
  with Whisper", not the Hub's "Automatic Speech Recognition"). The route
  imports its own file and passes `copy={copy}` to `ModelPage` (a hand-built
  header renders `copy.tagline` and `<AboutPage copy={copy} />`), and the build
  writes the same strings into `dist/<route>/index.html`. **Both halves are
  needed**: Google indexes the page *after* rendering it, and `createRoot`
  replaces the static `#root`, so text only in the static HTML is never indexed
  by Google; text only in the app is invisible to every crawler that runs no
  JavaScript. Sibling links in the static body are **titles only** — with
  descriptions, a page was mostly its neighbours' text and Google quoted the
  Depth Estimation sentence as Mask Generation's snippet. `PAGE_COPY`
  (`seo/copy/index.ts`) is build-only and `render.ts` takes copy as an argument,
  because the entry imports `render.ts`; `conventions.test.ts` fails by name on a
  route that skips its copy or an app module that imports the whole map, and
  `seo/copy/copy.test.ts` checks lengths, uniqueness across pages and that every
  alias is actually used. A new task needs a copy file and a title.
- **The site names its author, keeps notes, and gives each page its own card (#72).**
  `/about` says who builds the site, how models are chosen (the measured
  feasibility bar) and how pages are checked; home's `WebApplication` JSON-LD
  carries an `author` `Person` (`sameAs` the GitHub profile) and its
  `SoftwareSourceCode`, and `/about` is an `AboutPage` whose `mainEntity` is the
  same `Person` — all from `legal/site.ts` (`OPERATOR`, `AUTHOR_URL`,
  `SOURCE_URL`). **Notes** (`src/notes/`) are short write-ups led by the exact
  error string a developer searches for: metadata in `notes/meta.ts` (small —
  `SITE_PAGES` reads it, so it is in the entry), each body plain-data blocks in
  `notes/bodies/<slug>.ts` (inline `` `code` `` and `[label](/path)` only,
  parsed once by `notes/inline.ts` for both the build's HTML and the app's
  elements). The build writes the **whole article** into
  `dist/notes/<slug>/index.html` with `TechArticle` JSON-LD; the app's
  `notes_.$slug.tsx` loads the body through its loader (`import.meta.glob`, one
  chunk per note, so `notes/bodies/index.ts` is **build-only** — a static import
  of it in app code makes the glob's dynamic imports no-ops) and each page's HTML
  preloads its body chunk *before* the route chunk, or the app mounts an empty
  article over the static one. Each note names `related` task pages, which link
  back (`RelatedNotes` under "About this page", reading the path through
  `useRouter({ warn: false })` so router-less route tests render nothing).
  `notes.test.ts` holds every note to a 51-character title, a 70–150-character
  description, 350+ words and links that resolve. A route with a parameter
  (`/notes/$slug`) is one `ROUTES` line **per slug**, and `spa-rewrite.test.ts`
  matches the router's `$param` shape against them. **Share cards**: `npm run og`
  (`scripts/generate-og-cards.mjs`, Vite's module runner + the E2E Chromium)
  renders `public/og/<path>.jpg` per page and `og-image.png`; `render.test.ts`
  fails, naming the page, on a missing or a stale card — so a new page, or a
  changed heading or description, needs `npm run og`. `SITE_DESCRIPTION` is
  pinned equal in all three `index.html` description tags and the manifest.
- **The static HTML is the first paint, so it decides LCP and CLS (#67).**
  LCP is the largest text block painted, and `createRoot` replaces `#root`'s
  static summary once the entry chunk has run — 1.8 s later on a throttled
  phone. If the app then paints anything *larger*, that becomes LCP and LCP
  waits for the JS. So `/home`'s intro is shared copy (`HOME_LEAD` /
  `HOME_PRIVACY` in `src/seo/pages.ts`): the static page paints it as one
  `text-base` paragraph, the route splits it into two smaller `text-sm` ones.
  Lighthouse mobile went 79 → 99–100 on `/home`. Task pages still lose that
  comparison (their headers are richer JSX than the taxonomy description), so
  their LCP is JS-bound — #66's route splitting took it 4.05 → ~2.1 s. Layout shift has
  three rules: `'Geist Fallback'` in `index.css` is Arial/Liberation Sans
  reshaped to Geist (`size-adjust` **measured** from rendered widths, with a
  separate bold face — a `local()` face is never synthesised bold); a loading
  state has the **shape of its answer**; and anything tall that appears after
  load sits behind a closed `<details>` (the GPU card's limits table pushed
  `/home` down ~300 px on every machine *with* a GPU — invisible to a headless
  audit, which has none). `e2e/specs/web-vitals.spec.ts` asserts both against
  the built bundle by **geometry**, not paint timing, which headless Chromium
  does not report reliably. Contrast is computed from the shipped tokens and
  Tailwind's palette in `themeContrast.test.ts`, which also refuses the bare
  `text-amber-600` / `text-emerald-600` / `text-primary-foreground/<80` that
  measured under 4.5:1.
- **A smoke/deploy script never pipes a body into `grep -q` (or `grep -m1`
  without `|| true`).** Under `set -euo pipefail` the first is a race — grep
  exits at the match, the writer takes SIGPIPE, and a body that *matched*
  fails the check (it failed CI once) — and the second turns a missing header
  into a silent exit instead of a named failure. Capture the body, then match
  with `[[ == ]]`; `infra/smoke-frontend.test.ts` pins both.
- **IndexNow runs last in the deploy job and never fails it (#69).**
  `scripts/indexnow-submit.sh` diffs the live `seo-manifest.json` (a digest
  per page of what a crawler reads, written by the build, deliberately not the
  built HTML, whose chunk hashes change on most deploys) against the new one,
  POSTs only changed, new and removed pages, and uploads the new manifest
  **only on 200/202** — so `deploy-frontend.sh` must never upload it, or every
  diff would be empty. The key file `frontend/public/<32 hex>.txt` is public
  by design. Every problem is a warning annotation with exit 0; a network
  failure fetching the old manifest skips rather than resubmitting all pages.
  It also **dates the sitemap** (#72): the recorded manifest is
  `{ path: { digest, modified } }`, an unchanged digest keeps its date, and the
  built (undated) sitemap is re-uploaded with a `<lastmod>` per URL on every
  run that reaches the diff. The build never dates it — the build date on every
  page is a lastmod Google learns to ignore — and the script matches
  `renderSitemap`'s one-line `<url><loc>…</loc></url>` shape, pinned by a test.

Full procedure, backups and troubleshooting: `docs/guides/deployment.md` (§10 for
the static deploy).

---

## Docs (`docs/`)

The `docs/` folder is the single source of truth for project knowledge. It is kept in sync with the codebase.

**Structure:**
- `docs/standards/` — Coding standards, style guides, naming conventions, API contracts, the
  model-page interaction standard (`model-page-pattern.md`) and the model-visualization UI
  standard (`model-visualization.md`)
- `docs/guides/` — Step-by-step how-to guides, onboarding, local setup, deployment
- `docs/explanations/` — Concept explanations, design rationale, background context

**Dashboards** for the live site (described in `docs/guides/deployment.md` §10.8d):
[Google Search Console](https://search.google.com/search-console/index?resource_id=sc-domain%3Abenedictthekkel.com) · [Bing Webmaster Tools](https://www.bing.com/webmasters/backlinks?siteUrl=https://benedictthekkel.com/) · [PostHog](https://us.posthog.com/project/637451/dashboard/2171207)

Feature plans, ADRs, roadmaps and spike notes are **not files in `docs/`** — they are GitHub
issues. See *Planning Rules* below.

**Rules:**
- When a feature, API endpoint, or architectural pattern is added or changed, update the relevant doc in `docs/` as part of the same change
- New backend apps or frontend modules should have a corresponding explanation or guide in `docs/`
- API contract changes (new endpoints, modified request/response shapes) must be reflected in `docs/standards/`
- Architecture or design decisions must be recorded as an ADR in a GitHub issue labelled `plan`
  (open while active, closed when finalised)
- Docs are written for the next developer — assume no prior context

---

## Planning Rules (GitHub issues)

Every non-trivial feature or change must have a plan **before** implementation begins, and the
plan lives in a **GitHub issue** — never in a markdown file in the repo. There is no `docs/plans/`
folder; do not recreate one.

**Lifecycle:**

| Stage | What it means | Command |
|---|---|---|
| Open, `plan` label | Draft or in progress | `gh issue create --label plan --title "Plan: <Feature>" --body-file <file>` |
| Phase checkboxes ticked | Progress is visible on the issue itself | `gh issue edit <n> --body-file <file>` |
| Closed | Every phase ticked, tests green, commits on `develop` — the closed issue is the permanent record | `gh issue close <n> --comment "<what landed>"` (runs unattended) |
| Merged | The work becomes what has *shipped* — a release, separate from the issue | `git switch main && git merge --no-ff develop` (prompts) |

- Write the plan body to a scratch file first, then pass it with `--body-file` — it keeps long
  markdown intact. The scratch file is temporary; **never commit it**.
- Reference the issue from the work: `Closes #<n>` in the commit message or PR body.
- **An issue is a unit of merging, not of branching.** Its commits accumulate on `develop`, and
  it is closed as soon as they are all there and green — **closing does not wait for the `main`
  merge**, which is a release and prompts. So "closed" means done and integrated on `develop`;
  "on `main`" means shipped. Keeping the two distinct is what lets the close be autonomous
  without the word quietly coming to mean less than it did. See the git section under
  "Absolute Don'ts".
- **Closing a finished issue runs unattended, and should.** `gh issue close` publishes no
  content, one click in the GitHub UI undoes it, and the failure this rule guards against is
  the opposite one: completed work sitting open because nobody was there to approve a prompt.
  `gh issue create` and `gh issue edit` still prompt — those write content on the user's behalf.
- Roadmap/research issues (label `roadmap`) are **not plans** — they are the per-category research a
  plan gets written from, and they stay open **while the category is still unbuilt**.
- **A roadmap graduates to a file once its first route ships.** At that point it stops being
  research and starts documenting shipped code, which has to be reviewable in the same pull
  request as the code it describes — impossible in an issue body. Move it to
  `docs/roadmaps/<category>.md`, convert the `blob/main` URLs to relative links, and close the
  issue with a comment pointing at the file. `docs/roadmaps/audio.md` is the worked example.

**Issue title:** `Plan: <Feature Name>`

**Required plan body:**
```markdown
## Goal
One paragraph describing what this plan achieves and why.

## Background
Context and motivation. What problem does this solve?

## Phases

### Phase 1 — <Name>
- [ ] Task 1
- [ ] Task 2

### Phase 2 — <Name>
- [ ] Task 3

## Testing
- Unit tests: what to cover
- Integration tests: what to cover
- Manual verification steps

## Risks & Notes
Any known risks, open questions, or decisions deferred.
```

**Rules:**
- Plans are always phased — break work into discrete, independently deliverable phases
- Every plan must include a **Testing** section covering unit tests, integration tests, and manual steps
- Do not start implementation without a plan issue for any feature that touches more than one file
- Keep the phase checkboxes current as work progresses — the issue is the status
- **Close the issue as soon as the work lands on `develop`** — do not wait for the `main` merge,
  and do not wait to be asked. Closed issues are the record; never delete them
- `gh issue create` and `gh issue edit` write content on the user's behalf, so they **ask**.
  `gh issue close` does not, so it runs unattended

---

## General Rules
- Never mix backend and frontend concerns — they communicate only via the API contract
- Never commit `.env` files — use `.env.example` as the source of truth for required vars. Development is **one root `.env`** shared by both halves (Django reads `../.env`, Vite `envDir: ".."`, only `VITE_*` reach the bundle); production is `.env.prod` (`.env.prod.example`), always passed with `--env-file` (the justfile's `prod_compose` variable). `backend/tests/test_env_config.py` fails if a required settings variable is missing from its example, a config file names `backend/.env`/`frontend/.env`, or a prod compose command drops `--env-file`; `envExposure.test.ts` fails if a backend key reaches the bundle or a `VITE_*` key the app reads is undocumented. Never `cat` the `.env` — `just env` masks values
- All DB access goes through Django ORM — never raw SQL unless absolutely necessary, and always parameterised
- Prefer explicit over implicit — readable code over clever code
- Write for the next developer, not just for today
- Keep `docs/` up to date — code changes and doc changes travel together

---

## Absolute Don'ts

These actions must **never** be performed without explicit user confirmation:

**Git operations — the fence is graded, because commits and pushes are not the same risk.**

*Unattended (reversible, and the reflog recovers them):* `git add`, `git commit`,
`git switch`, `git stash` — **on `develop`, never on `main`.** The assistant commits because
it was asked to; the permission only removes the prompt.

*Work lands on `develop`; do not open a branch per issue.* `develop` is the integration
branch and the issues in this repo are phased plans that touch the same files days apart, so
a branch per issue produces branches that conflict with each other rather than with `main`.
Before committing, check `git branch --show-current`; if it isn't `develop`, `git switch
develop` — switch, don't branch. A `<type>/<topic>` branch (`feat/`, `fix/`, `chore/`) is for
when the **user asks** for one — a throwaway spike, or work that must be reviewed as its own
PR — and it branches from `develop`.

*Commit by path.* Other sessions may share this working tree and have changes of their own
staged; a bare `git commit` takes the whole index and sweeps them in. Commit with an explicit
pathspec (`git commit -- <paths>`), after checking `git status` and `git log -3` — HEAD may have
moved. See `docs/guides/ai-guardrails.md` §3.

*Merging `develop` into `main` is a release, not the thing that finishes an issue.* An issue
finishes — and is closed, unattended — when every phase is ticked, its tests are green and its
commits are on `develop`. The merge is what makes that work *shipped*: `git switch main`,
`git merge --no-ff develop` (so the issue's commits land as one legible unit), push. Merge
whole issues only — half an issue sitting on `develop` is why the merge waits, not a reason to
cherry-pick — and never commit directly on `main`. Both the merge and the push prompt.

*Never run autonomously — confirm first:*
- `git push` — do not push to any remote
- `git rebase` / `git merge`

*Never at all (denied in `.claude/settings.json`):*
- `git push --force` / `git push -f` — drops commits nobody else has fetched
- `git reset --hard` — destructive, cannot be undone
- `git clean` — untracked files were never in the object store; the reflog cannot help
- `git branch -D` — do not delete branches
- `git checkout .` — discards the working tree wholesale

A pattern deny is not a security boundary (`git push origin +main` force-pushes without the
string `--force`). The real protection is branch protection on `main` plus working on `develop`
— see [`docs/guides/ai-guardrails.md`](../docs/guides/ai-guardrails.md).

**GitHub (remote) — never run autonomously:**
- `gh issue create` / `gh issue edit` — these write content on the user's behalf
- `gh pr create` / `gh pr merge`

**GitHub — the one remote verb that does run autonomously:**
- `gh issue close` — it publishes nothing, one click undoes it, and an issue whose work has
  landed on `develop` should not stay open waiting for a prompt. Close it with a comment
  saying what landed.

**File system:**
- `rm -rf` on any non-temporary directory
- Deleting migration files

**Infrastructure:**
- Running `docker compose down -v` (destroys DB volumes)
- Modifying shared environment files (`.env`) in-place

**Process:**
- Bypassing pre-commit hooks (`--no-verify`)
- Dropping or truncating database tables directly
