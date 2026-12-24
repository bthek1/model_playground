# Frontend conventions

Rules for `frontend/`. The task page contract is in [`docs/standards/model-page-pattern.md`](model-page-pattern.md).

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

## Application rules

- React 19 + TypeScript ~6.0 + Vite 8 (dev server on `:5180`). Functional components only.
- All API calls go through `src/api/client.ts` (Axios + JWT with silent 401 refresh). Its base URL is **empty by default** — requests hit `/api` on the page's own origin and the Vite dev server proxies them to `VITE_API_PROXY_TARGET`. This keeps LAN/HTTPS access working: a page served from `https://192.168.x.x:5180` calling `http://localhost:8006` directly is blocked by mixed content, CORS, and Local Network Access.
- Server state lives in TanStack Query; global UI flags in Zustand + Immer (`src/store/`, one file per concern) — never put server data in Zustand.
- The sidebar is **taxonomy-driven**: categories/tasks live in `components/layout/taskTaxonomy.ts` (data), rendered by `components/layout/Sidebar.tsx`. To add a task, add a data entry — map it to a real route via `REAL_ROUTES` (e.g. the Theory tools Linear Model Training → `/training` and Tensor Arithmetic → `/tensor`). **The sidebar lists only tasks that have a page** (#59): `task()` throws on a label with no route, and there is no `/tasks/$slug` placeholder any more. A Hub task with no page is absent from the sidebar, and why it has none lives in its category roadmap. Per-category expand state is in `store/ui.ts`.
- Forms use React Hook Form + Zod schemas (`src/schemas/`, one file per domain).
- Styling is Tailwind v4 (CSS-first, no config file) + shadcn/ui in the **`base-nova`** style, built on **`@base-ui/react`** primitives (NOT Radix). Add components with `npx shadcn@latest add <component>`.
- Charts: ECharts, always via the lazy `src/components/charts/EChart.tsx` wrapper (`echarts` is heavy — keep it code-split). Render Markdown/LLM output with `src/components/Markdown.tsx` (`react-markdown` + `remark-gfm`).
- **A dynamic `import()` of a module something else imports statically does nothing.** Rolldown says so — `[INEFFECTIVE_DYNAMIC_IMPORT] … is dynamically imported by X but also statically imported by Y, dynamic import will not move module into another chunk` — and Rolldown reports it as a **warning, not an error** — so since #66 `vite.config.ts` turns it into a build failure. `useRanking` awaited `import("@/model/similarity")` while four other modules imported it statically: the module stayed in the entry chunk and the await bought nothing but a microtask on the dense-search path. Code-splitting works only if **every** importer is lazy, which is why `EChart.tsx` is a wrapper rather than a convention — one static import of `echarts` anywhere undoes it, and `npm run check:bundle` is what fails then. Grep for the module's other importers before reaching for `await import`.
- **Routes are code-split automatically (#66).** `autoCodeSplitting` in the router's Vite plugin puts each route component in its own chunk, so a visitor landing on `/asr` no longer parses `/rl`, `/graph` and the tabular pages. Measured: the entry plus the chunks it imports statically went **1,897 → 524 KB raw, 577 → 171 KB gzip**, and Lighthouse mobile on `/home`, `/asr` and `/text-classification` went 77–87 → 97 with LCP 4.05 → ~2.1 s (local `vite preview`). Four rules keep it working: **the router plugin comes before `react()`** (it refuses to build otherwise); it is **off under Vitest**, because route tests read `Route.options.component` synchronously and a split route hands back a lazy wrapper; **nothing outside `src/routes/` imports a route module** (`src/seo/preload.test.ts` scans for it — the sidebar, taxonomy and head code import data only); and an **`INEFFECTIVE_DYNAMIC_IMPORT` warning now fails the build** (`build.rolldownOptions.onwarn` in `vite.config.ts`) instead of surviving a green one. Each page's HTML preloads its own route chunk and that chunk's static imports (`src/seo/preload.ts`, which **throws at build time** for a page whose route did not split), and `e2e/specs/code-splitting.spec.ts` deep-loads every sitemap URL and asserts each one fetched its chunks and mounted. `check:bundle` budgets the entry's **static closure** (560 KB raw / 185 KB gzip — Rolldown hoists shared code out of `index-*.js` once routes split, so that file alone undercounts) and **every route** on top of it, in two tiers: the 17 vision and multimodal routes carry Transformers.js for `RawImage` (225 KB gzip), every other route gets 40 — so a text page that pulls the runtime in fails by name.
- **Every task page is the same pipeline: Select → Load → Run → Output** — pick a model, load its weights, run it on an input, show the result. This is the standard in [`docs/standards/model-page-pattern.md`](model-page-pattern.md); read it before adding a task route. Two state machines, kept orthogonal: **load** (`idle → loading → ready | error`, with `progress` as a self-loop, `retry(overrides?)` out of `error` and `cancel()` back to `idle`) and **run** (id-correlated requests, `running` derived from an in-flight *count*, never a boolean). The plumbing lives once in `model/useModelWorker.ts`; task hooks (`useTts`, `useAsr`, `usePipeline`, `useAudioClassifier`, `useEnhance`, `useVad`) are thin wrappers returning the same contract — `status`/`idle`/`loading`/`ready`/`progress`/`loadProgress`/`loadedInMs`/`backend`/`load`/`retry`/`cancel`/`run`/`running`/`result`/`error`. The shell is `components/model/` (`ModelPage` + `ModelPicker`/`ModelStatus`/`InputPanel`/`OutputPanel`, plus `DeviceStatus` for pages that probe a GPU instead of downloading weights). Never re-derive the pending map, the teardown, or a bespoke page shape. Nothing downloads until the user asks: `idle` is the default and the size estimate + large-model warning are shown first — quoted **once**, by `ModelPicker`; `ModelStatus` must not repeat the number. Errors render in the slot that produced them.
- **The route-to-shell wiring is shared too (#58, page-pattern §4c).** `model/useTaskSlots.ts` returns `picker`/`status` props to spread onto `ModelPicker`/`ModelStatus`, the error split as two **named** fields (`loadError`, `runError`), and re-probes the cache on `ready`; `components/model/RunButton.tsx` is the GENERATE trigger (spinner + running label, and it swallows a rejected `onRun` because the hook already reports it in OUTPUT). A route overrides one field *after* the spread rather than abandoning the helper; the bespoke pages (`/rl`, `/graph`, tabular) wire by hand where it does not fit. `useModelSelection` has no `onLoad`/`onCancel` any more — they were pass-throughs. Catalogue entry types extend `CatalogueEntry` (`model/catalogue.ts`: id/label/hint/params/bytes/backends, named once — `ModelPicker`'s `PickableModel` is now an alias) and task hooks look entries up with `useCatalogueEntry`. A ranked label list is `components/model/ScoreList.tsx` whatever the modality (`format="percent"` where a page reads that way); the graph pages share `components/graph/ArchPicker.tsx` and the `Fact`/`Score` cells in `components/viz/readout.tsx`. `src/__tests__/conventions.test.ts` reads the source and fails, naming the file, if a route that calls `useModelSelection` skips `useTaskSlots` or its test skips `describeTaskPageContract`, if a route hand-writes the error split, `useCacheRefresh` or a spinner trigger, or if a hook hand-writes the catalogue lookup.
- **Two buttons on a task page spend anything, and they are LOAD and GENERATE.** SELECT and INPUT are *choices* — free, reversible, and they commit to nothing. **Only LOAD loads:** not arriving at the page, not switching models, not returning to a page you used before, and **not a cache hit** (cached weights make the click cheap, not unnecessary — they still cost memory, a GPU device and a warm-up). **Only GENERATE runs:** picking a sample, dropping a file, finishing a recording, placing a point on a picture, or editing a prompt/label/template beside the input all land in INPUT and stop there. A row of five samples that each ran the model meant browsing cost five inferences; that is the failure mode. The corollary: **the input sources are not gated on `ready`** — only the GENERATE trigger is. A control that merely re-reads a result in hand (`/vad`'s threshold, detection's floor, segmentation's opacity) still re-derives on the main thread without a press, because it spends nothing.
- **A model page survives a refresh by restoring the selection, not the session and not the load.** A Worker cannot outlive a page load. `store/models.ts` persists the selected model and *only* that — it declares `partialize` so a stale `autoResume` key from an older build cannot revive the auto-resume behaviour. `model/cache.ts` still probes Transformers.js's `transformers-cache` bucket (answering "not cached" on any failure), but only to change the LOAD button's words to "Load model (cached)" — an informed click, never an absent one. The LOAD slot's bar reports the **aggregate** from `model/progress.ts` — monotonic percent by bytes, indeterminate until a size is known, warm-up as its own phase, no ETA — never a raw per-file `progress_callback` event, which restarts at zero for each of a model's 4–8 files.
- **The input is held state, not an event.** `hooks/useImagePick.ts` and `hooks/useAudioPick.ts` (with `components/vision/ImageSourcePanel.tsx` / `components/audio/AudioSourcePanel.tsx`) own the decode and hand the run a copy — `useAudioPick`'s `take()` returns `clip.audio.slice()` because every audio worker detaches the buffer it is given, and `toPayload` copies by default for the same reason. Neither pick hook takes an "on picked" callback; `useImagePick` used to, thirteen routes fired an inference from it, and the parameter is **gone** rather than unused so it cannot return one route at a time. Pressing GENERATE twice, or changing a parameter and pressing again, must cost one decode and two inferences. OUTPUT renders the frame/clip captured **inside** the run, never the input currently held, or a new pick restyles the previous result.
- **Every task page is the same four-stage pipeline** — SELECT → LOAD → RUN → OUTPUT — specified in
  [`docs/standards/model-page-pattern.md`](model-page-pattern.md). The shared worker
  plumbing lives in **`src/model/useModelWorker.ts`**: worker lifecycle keyed on a `key` string, the
  id-correlated pending table, and the two state machines (A: `idle → loading → ready | error` with
  `retry()`; B: per-request, `running` is an **inflight count**, never a boolean — a boolean lies the
  moment two requests overlap). Task hooks (`useAsr`/`useTts`/`usePipeline`) are thin typed wrappers;
  don't reimplement the plumbing. Worker messages share one envelope (`ModelRequest`/`ModelResponse`
  in `src/model/types.ts`) with only the payload per task.
- **The page is horizontal, not one column** (page-pattern §4/§4a). SELECT + LOAD collapse into a
  ~20rem **setup rail**; RUN + OUTPUT sit side by side as the **workbench**, so a result never lands
  below the fold and there is no scroll between the input being edited and the output being judged.
  One column below `md`, a horizontal setup strip over side-by-side work columns at `md…xl`, all
  three at `xl`. Placement is by CSS-grid **area** — **DOM order stays 1→2→3→4 at every breakpoint**,
  so never reorder the source to move a band. Both work columns need `min-h-0 min-w-0` or the inner
  scroll won't engage and a wide result pushes the page sideways; the height clamp starts at `md` so
  a phone is never trapped in a scroll container. The transport row is `sticky bottom-0`, never
  `mt-auto`-pinned — pinning opens a chasm on any task whose input is short.
- **Route tests start from `src/test/taskPage.tsx`** (#58): `idleTask`/`readyTask`/`loadingTask`/`loadErrorTask` build the mocked hook result, `routeComponent()` reads the page off the real `createFileRoute` (no router mock), and `describeTaskPageContract()` registers the checks identical on every page — no load on arrival, LOAD from slot 2, four slots with `output-empty`, GENERATE shut until `ready`, each error in its slot. It is **additive**: "choosing an input runs nothing" and "the input survives its run" stay in the route's own file. `token-classification.test.tsx` is the reference.
- **Testing a task page** has a fixed shape (see §8 of the page-pattern standard, which lists the `data-testid` contract — `slot-1`…`slot-4`, `output-panel`, `output-empty`, `model-ready`, `error-note` — shared by Vitest and Playwright). Every task page test asserts: nothing downloads on mount (hook called with **no `autoLoad` argument** — its default is `idle` — **and** `load` not called); a refresh restores the selection and leaves the page `idle` **even with the weights cached**; **choosing an input runs nothing** (pick a sample while `ready`, assert `run` was not called and `output-empty` is still there, then press the trigger and assert it was — the single most valuable assertion here, because an input that silently starts an inference looks like a working page); **the input survives its run** (press twice, assert one `fetch`/`decodeToMono`/`recordMic` against two `run` calls); `load`/`retry` fire from the LOAD slot; all four slots render with `output-empty` before any run; the GENERATE trigger is disabled until `ready` while the input sources are not; and errors land in the slot that produced them. A band is a labelled `region`, so `getByLabelText` can match both a band and a field inside it — query by role, or by the field's own control. **Layout is never a Vitest assertion** — jsdom has no geometry, so route tests check presence and order only, and the arrangement (side-by-side columns, output above the fold, no horizontal overflow, no transport chasm) is asserted in `e2e/specs/model-page.spec.ts`.
- **Testing a *task hook* is a different job from testing its route, and one assertion carries most of it: which model id reached the pipeline.** A task hook is a thin wrapper, so the bugs available to it are all of the form "the control changed a label and not the checkpoint" — `useTranslate` is the pure case, since a Marian pair *is* a direction, so a hook that accepted `{ from, to }` and dropped them would keep translating correctly in the direction it was built for and every output assertion would still pass. Assert `useTextPipeline` was called with `(meta.task, meta.id, autoLoad, meta.dtypes)`, across **every** catalogue entry rather than one. Two mechanics that matter: **hoist the `load` mock so it is stable across renders** — returning a fresh `vi.fn()` from the mock factory makes every re-render look like a new hook, and `setResult` re-renders, so "did it load" becomes unanswerable and a call-count assertion fails for the wrong reason; and **`expect.anything()` rejects `undefined`**, so an entry with no `dtypes` needs the real value (`meta.dtypes`) rather than a wildcard — which is worth asserting explicitly, since "no precision pin" is a catalogue answer and a pin arriving later should be a deliberate edit with a measurement behind it.
- **Visualizing models & their structure** follows [`docs/standards/model-visualization.md`](model-visualization.md) — a shared grammar of stage/arrow schematics, canvas weight/activation heatmaps (diverging red=+/blue=−, alpha=magnitude), param chips, theme-token colors, and lazy charts. The primitives live in `components/viz/` (`schematic.tsx`: Stage/Arrow/ParamChip · `heatmap.tsx`: HeatmapTile/DivergingLegend · `PanZoom.tsx`: a drag/wheel/fit surface for any child, with an optional `onScaleChange` for a canvas that must keep its strokes a constant size on screen); the Training route (`components/training/`) and Tensor route (`routes/tensor.tsx`) are the reference callers, and the three graph routes use `PanZoom`. Reuse those primitives; don't invent parallel ones.
- **Analytics records what the app did, never what it was given (#60).** Everything goes
  through the facade in `src/analytics/` (`track`, `pageview`); properties pass a **closed
  allowlist** (`schema.ts` — never `events.ts`: EasyPrivacy blocks `/analytics/event` and the dev server stops booting; identifier-shaped strings only, errors as an `errorKind` category,
  never the message), and `client.ts`'s `beforeSend` rebuilds every payload from a strict SDK
  list and replaces the URL with origin + route **pattern**. Load/run events are emitted once,
  in `useModelWorker`; a new bespoke trigger sends at most `feature_used` with a fixed enum —
  never a row count, column, file name, prompt or metric of the user's data. It is **off
  unless the build has `VITE_POSTHOG_KEY`** (CI's shipped build only, a repository
  *variable*); off, nothing is imported. `posthog-js` is imported only in
  `analytics/client.ts`, only by dynamic import (`module.slim.no-external`: 49 KB gzip, no
  script loader), and `conventions.test.ts` + `check:bundle` fail otherwise. The personal
  `phx_` key is used only by `just posthog-setup`; `check:bundle` fails on any `phx_` in
  `dist/`. Events go same-origin to `/ingest/*` (a CloudFront ordered behaviour with its own
  strip function — never `spa-rewrite`). `analytics.spec.ts` is the privacy guard: a typed
  sentence and a fitted CSV must appear in no **decoded** payload — and PostHog drops headless
  browsers as bots, so a spec must look like a browser and assert the payload is non-empty. See
  [`docs/explanations/analytics.md`](../explanations/analytics.md).
- **A legal claim on screen is asserted by a test (#62).** `/privacy`, `/terms`, `/licences`
  and `/accessibility` are lazy routes (`*.lazy.tsx`, kept out of the entry chunk) linked by
  `LegalFooter` in `AppLayout`, and every list on them is rendered from data the code uses:
  `legal/recipients.ts` (each host the browser contacts — a new CDN, mirror or font is a new
  row, and nothing detects it for you), `legal/storage.ts` (`conventions.test.ts` scans for
  every storage key and names an undisclosed one), `legal/catalogues.ts` (every model
  catalogue; an exported `*_MODELS` array missing from it fails by name). Pages gate on the
  same flags as the behaviour: no PostHog sentence without `ANALYTICS_ENABLED`, no accounts
  without `BACKEND_ENABLED`. **Licences are keyed by Hub repo** in `model/licences.ts`, not
  per entry — `entryRepos()` resolves pairs — and a mirror's licence is its **upstream's**
  (`from`), with `hub` the card's `license:` verbatim, re-checked by `just fe-e2e-models`.
  `ModelPicker` renders the line and a row badge for anything not permissive, so routes wire
  nothing; restricted terms need a `note`. Generative pages pass `generated=` to
  `OutputPanel`. The build writes `dist/THIRD-PARTY-NOTICES.txt` via
  `scripts/third-party-notices.mjs`, registered in **both** `plugins` and `worker.plugins`
  (workers hold Transformers.js and ORT), and fails on a licence off its allowlist.
  `CONTACT_EMAIL` must be a live inbox before a deploy. See
  [`docs/explanations/legal.md`](../explanations/legal.md).
- **The system panel reports load and capacity, never utilisation — and samples nothing while it is shut.** `src/telemetry/` (samplers + the 1 Hz loop), `components/telemetry/` (the cards) and `components/layout/RightPanel.tsx` (docked `aside` at `lg`, a Sheet below it, `Alt+Shift+M`). A browser exposes **no** host CPU percent, **no** GPU utilisation and **no** VRAM, so every metric is a `Metric<T>` — `{ status: "ok", value }` or `{ status: "unavailable", reason }`, never a zero standing in for "unknown" (`telemetry/types.ts`), and each card carries one line saying what its number *is*. The observer-effect rules are the acceptance criteria: one interval, only while open **and** the tab visible; samples in fixed-capacity ring buffers behind refs (never Zustand, never TanStack Query); the cache walk every 10th tick; a slow tick **skipped, not queued**; closing clears the history rather than drawing a chart across the gap. Sparklines are inline SVG per the viz standard §5 — no `echarts` in this panel. GPU bytes are a **ledger, not a probe** (`webgpu/allocations.ts`): free buffers with `releaseBuffer()` instead of `.destroy()`, and because every kernel runs in a worker realm the worker publishes its ledger to the page over a `MessagePort` handed out by `createWebGPUWorker()` — a `BroadcastChannel` is origin-wide and would fold a second tab's allocations into this page's total. `useModelWorker` reports its inflight count and download bytes to `telemetry/activity.ts` (nothing outside the hook can observe either); the `ModelRequest`/`ModelResponse` envelope does **not** grow a telemetry variant. See [`docs/explanations/telemetry-panel.md`](../explanations/telemetry-panel.md).
- Tests: Vitest + Testing Library + MSW (`src/test/server.ts`, `handlers.ts`). `src/test/setup.ts` also polyfills `localStorage` because Node ≥25 ships a stub that shadows the DOM env's.
- **End-to-end tests are Playwright** (`e2e/`), covering what happy-dom can't: routing/app shell, real-browser auth, and WebGPU. Default run is fully mocked (no backend); `@backend`-tagged specs need `just be-seed-e2e`, and
  `@slow`-tagged specs (real Hugging Face downloads + real ONNX sessions) need `just fe-e2e-slow` (or the per-route `fe-e2e-enhance` / `fe-e2e-vad` / `fe-e2e-asr-live` / `fe-e2e-vision` / `fe-e2e-link` / `fe-e2e-graphcls`; `fe-e2e-models` is the seconds-long id + dtype check in `model-ids.spec.ts`, across every modality). Import `test`/`expect` from `e2e/fixtures/base`, not `@playwright/test`. Shared page-object verbs (`load`, `waitForReady`, `backend`, `sizeNote`, `blockModelDownloads`) live on `ModelPageObject`, not on a modality subclass. Two traps: never `page.route("**/api/**")` (it also matches `/src/api/*` module URLs and stops the app booting), and keep the `test.include`/`test.exclude` block in `vite.config.ts` pinned to `src/` or Vitest swallows the E2E specs. **A `@slow` spec asserts a known label on a known input** — "a result appeared" would have passed while a quantized model called a tiger a snake. See [`docs/guides/e2e-testing.md`](../guides/e2e-testing.md).
