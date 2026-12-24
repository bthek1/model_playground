# Frontend conventions

Rules for `frontend/`. The task page contract is in [`model-page-pattern.md`](model-page-pattern.md).
Rules for one module are in [`docs/modules/`](../modules/).

**Stack:** React 19, TypeScript ~6.0, Vite 8 (dev server on `https://localhost:5180`), TanStack Router
and Query v5, Axios, Tailwind CSS v4, shadcn/ui (`base-nova` style on `@base-ui/react`), React Hook
Form, Zod, Zustand with Immer, Vitest, MSW, Playwright, date-fns, ECharts, react-markdown, ESLint 10.

## Code

- Use functional components only. Put logic in hooks under `src/hooks/`, not in components.
- TypeScript is strict. Do not use `any`. API response types live in `src/types/`.
- Import through the `@/` alias (`src/`). Do not use `../../` across feature folders.
- Merge conditional classes with `cn()` from `src/lib/utils.ts`.
- Format dates through `src/lib/date.ts`, never `date-fns` directly.
- Read environment variables as `import.meta.env.VITE_*`. Document each new key in the root
  `.env.example`, or `envExposure.test.ts` fails.

## Data and state

| State | Tool | Rule |
|---|---|---|
| Server data | TanStack Query | Keys are constants in `src/api/queryKeys.ts`. A mutation invalidates its queries on success |
| Global UI flags | Zustand with `immer` | One file per concern in `src/store/`. Never put server data here |
| Local state | `useState`, `useReducer` | |
| Forms | React Hook Form and Zod | One schema file per domain in `src/schemas/`. Use the shadcn `Form` primitives |

- All API calls go through `src/api/client.ts` (Axios, JWT, silent refresh on 401).
- Its base URL is **empty by default**. The app calls `/api` on its own origin, and Vite proxies that to
  `VITE_API_PROXY_TARGET`. An HTTPS page that calls `http://localhost:8006` directly is blocked by
  mixed content, CORS and Local Network Access.
- Gate every new `/api` caller on `BACKEND_ENABLED` from `src/lib/features.ts`, then add it to
  `API_CALLERS` in `conventions.test.ts` with its reason.
- `store/models.ts` persists the selected model and nothing else. Its `partialize` stops an old
  `autoResume` key from bringing back automatic loading.

```ts
const mutation = useMutation({
  mutationFn: createUser,
  onSuccess: () => queryClient.invalidateQueries({ queryKey: queryKeys.users.all }),
})
```

## Routes and the sidebar

- Routes are files under `src/routes/`. Loaders fetch through the QueryClient
  (`ensureQueryData`) before the page renders.
- The sidebar is data. Add a task in `components/layout/taskTaxonomy.ts` and map it in `REAL_ROUTES`.
- The sidebar lists only tasks that have a page (#59). `task()` throws on a label with no route. The
  category roadmap records why a Hub task has no page.

### Code splitting (#66)

`autoCodeSplitting` gives each route its own chunk. The entry and its static imports went from
1,897 to 524 KB raw (577 to 171 KB gzip). Lighthouse mobile on `/home`, `/asr` and
`/text-classification` went from 77–87 to 97, and LCP from 4.05 to about 2.1 s. To keep it working:

- The router plugin comes **before `react()`** in `vite.config.ts`.
- Splitting is **off under Vitest**, because route tests read `Route.options.component` synchronously.
- **Nothing outside `src/routes/` imports a route module.** `src/seo/preload.test.ts` checks this.
- **A dynamic `import()` splits nothing if any other module imports the target statically.** Rolldown
  reports `INEFFECTIVE_DYNAMIC_IMPORT` as a warning, so `vite.config.ts` turns it into a build
  failure. Search for other importers before you write `await import`.
- Each page's HTML preloads its own route chunk (`src/seo/preload.ts`). The build throws if a page did
  not split. `e2e/specs/code-splitting.spec.ts` loads every sitemap URL.
- `npm run check:bundle` budgets the entry's static closure (560 KB raw, 185 KB gzip) and each route:
  225 KB gzip for the 17 vision and multimodal routes that carry Transformers.js, 40 KB for the rest.

## UI

- Tailwind v4 is CSS-first: `@import "tailwindcss"` in `src/index.css`, and no `tailwind.config.js`.
- Theme through CSS variables. Do not override them with arbitrary values.
- Add components with `npx shadcn@latest add <component>`. Do not edit the generated files in
  `src/components/ui/`.
- Charts use ECharts through the lazy `components/charts/EChart.tsx`. One static import of `echarts`
  anywhere puts it in the entry chunk, and `check:bundle` fails.
- Render Markdown and model output with `components/Markdown.tsx`. It passes on only `children` and
  `className`, so put a `data-testid` on a wrapper.
- Draw models with the primitives in `components/viz/` (`schematic.tsx`, `heatmap.tsx`,
  `PanZoom.tsx`, `readout.tsx`). See [`model-visualization.md`](model-visualization.md).

### Base UI, not Radix

- **There is no `asChild` and no `Slot`.** Use `render`: `<Button render={<Link to="/x" />} />`.
- **`FormControl` wraps exactly one React element.** It merges ARIA and id props with `useRender`, so a
  string, a fragment or several children break it.
- **`ref` is a plain prop.** The `ui/` wrappers spread `{...props}` onto the primitive. If you add
  `forwardRef`, React Hook Form's `{...field}` no longer binds to `<Input>`.

## Task pages

[`model-page-pattern.md`](model-page-pattern.md) owns the contract. In short:

- SELECT and INPUT are free choices. Only LOAD loads, and only GENERATE runs. A cache hit does not
  load by itself. A control that re-reads a result in hand (a threshold, an opacity) may re-derive.
- Wrap `model/useModelWorker.ts`. `running` is a count of requests in flight, never a boolean.
- Wire a route with `model/useTaskSlots.ts`, `RunButton`, `ScoreList` and `useCatalogueEntry`. Override
  one field after the spread instead of leaving the helper. `conventions.test.ts` names a route or
  hook that wires these by hand.
- The input is held state. `useImagePick` and `useAudioPick` own the decode and give each run a copy,
  because the workers detach the buffer they receive. Neither takes an "on picked" callback.
- OUTPUT shows the input captured inside the run, not the one held now.
- DOM order is always 1, 2, 3, 4. Place bands with CSS grid areas.

These areas have their own pages: [analytics](../explanations/analytics.md),
[legal pages and model licences](../explanations/legal.md) and the
[system panel](../explanations/telemetry-panel.md).

## Tests

**Write a Vitest test by default.** Use Playwright for what happy-dom cannot do: layout, real-browser
auth, the app shell and WebGPU. See [`e2e-testing.md`](../guides/e2e-testing.md).

- Vitest runs in `happy-dom`. `src/test/setup.ts` starts MSW and installs a `localStorage` polyfill,
  because Node 25 and later ship a stub that hides the DOM one.
- Put a component or hook test beside its source. Route tests go in `src/__tests__/routes/`.
- Never make a real HTTP call. Default MSW handlers are in `src/test/handlers.ts`, and a test
  overrides one with `server.use(...)`. Shared payloads in `src/test/fixtures/` also feed the
  Playwright mock.
- Keep `test.include` and `test.exclude` in `vite.config.ts` pinned to `src/`, or Vitest picks up the
  E2E specs.

### Route tests

Start from `src/test/taskPage.tsx`. `idleTask`, `readyTask`, `loadingTask` and `loadErrorTask` build the
mocked hook. `routeComponent()` reads the page from the real route. `describeTaskPageContract()`
registers the checks every page shares. `token-classification.test.tsx` is the reference. Add two
tests of your own:

- **Choosing an input runs nothing.** Pick a sample while `ready`, assert `run` was not called and
  `output-empty` is still there, then press the trigger. This is the most valuable assertion, because
  a page that runs by itself looks like a working page.
- **The input survives its run.** Press twice, and assert one decode and two `run` calls.

A band is a labelled `region`, so `getByLabelText` can match the band and the field inside it. Query by
role. Never assert layout in Vitest: happy-dom has no geometry.

### Task hook tests

The bug a thin hook can have is that a control changes a label and not the checkpoint. Assert which model
id reached the pipeline: `useTextPipeline` called with `(meta.task, meta.id, autoLoad, meta.dtypes)`,
for **every** catalogue entry.

- **Hoist the `load` mock.** A new `vi.fn()` per render makes each re-render look like a new hook.
- **`expect.anything()` rejects `undefined`.** Pass the real `meta.dtypes` for an entry with no pin.
