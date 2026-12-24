# AGENTS.md

Rules for every coding agent in this repo. This file holds rules and pointers only. The
detail is in `docs/`. Read the page for the module you touch before you edit it.

## What this repo is

**Model Playground** runs ML models in the browser, on the user's own GPU or CPU. It is a
decoupled monorepo.

- `backend/`: Django REST Framework API (Python 3.13, PostgreSQL, Celery). It is a **model
  registry**: catalogue metadata and inference-run records. It never runs inference.
- `frontend/`: React 19 SPA (TypeScript, Vite, TanStack Router and Query). Inference runs here,
  in Web Workers. The browser fetches model weights from a CDN, never through Django.
- `infra/`: Pulumi for the static site at `https://playground.benedictthekkel.com` (S3 and
  CloudFront).

The halves share no code. The `/api/` contract is their only interface.

Two client-side runtimes exist, and one never imports the other:

1. `src/webgpu/`: hand-written WGSL kernels with no ML framework.
2. `src/audio/`, `src/vision/`, `src/multimodal/`, `src/text/`: pretrained checkpoints on
   Transformers.js or ONNX Runtime Web.

`src/tabular/`, `src/forecast/`, `src/theory/` and `src/rl/` download no checkpoint. They fit or
compute in the tab.

## Read before you edit

| You touch | Read |
|---|---|
| `backend/` | [`docs/standards/backend.md`](docs/standards/backend.md) |
| Anything in `frontend/` | [`docs/standards/frontend.md`](docs/standards/frontend.md) |
| An API endpoint | [`docs/standards/api-contracts.md`](docs/standards/api-contracts.md) |
| Any task page | [`docs/standards/model-page-pattern.md`](docs/standards/model-page-pattern.md) |
| A new task page or model | [`docs/modules/cut-routes.md`](docs/modules/cut-routes.md), then [`docs/guides/adding-a-task-page.md`](docs/guides/adding-a-task-page.md) and [`docs/guides/adding-a-model.md`](docs/guides/adding-a-model.md) |
| A schematic, heatmap or chart | [`docs/standards/model-visualization.md`](docs/standards/model-visualization.md) |
| `src/webgpu/` | [`docs/modules/webgpu.md`](docs/modules/webgpu.md) |
| Graph pages | [`docs/modules/graph.md`](docs/modules/graph.md) |
| `src/model/`, `src/audio/` | [`docs/modules/audio.md`](docs/modules/audio.md) |
| `src/vision/` | [`docs/modules/vision.md`](docs/modules/vision.md), and `audio.md` for the shared rules |
| `src/multimodal/` | [`docs/modules/multimodal.md`](docs/modules/multimodal.md) |
| `src/text/` | [`docs/modules/text.md`](docs/modules/text.md) |
| `src/tabular/` | [`docs/modules/tabular.md`](docs/modules/tabular.md) |
| `src/forecast/` | [`docs/modules/forecast.md`](docs/modules/forecast.md) |
| `src/theory/` | [`docs/modules/theory.md`](docs/modules/theory.md) |
| `src/rl/`, `/robotics` | [`docs/modules/rl.md`](docs/modules/rl.md) |
| `infra/`, CI, deploy scripts, `src/seo/`, `src/notes/` | [`docs/modules/deployment.md`](docs/modules/deployment.md) |
| `src/analytics/` | [`docs/explanations/analytics.md`](docs/explanations/analytics.md) |
| `src/legal/`, a model licence | [`docs/explanations/legal.md`](docs/explanations/legal.md) |
| `src/telemetry/` | [`docs/explanations/telemetry-panel.md`](docs/explanations/telemetry-panel.md) |
| Playwright specs | [`docs/guides/e2e-testing.md`](docs/guides/e2e-testing.md) |
| Docs, plans, roadmaps | [`docs/standards/documentation.md`](docs/standards/documentation.md) |

The full index is in [`README.md`](README.md#documentation). System design is in
[`docs/explanations/architecture.md`](docs/explanations/architecture.md). Category roadmaps are
in `docs/roadmaps/`.

## Commands

The [`justfile`](justfile) wraps every workflow. `just --list` shows them all.

```bash
just dev                 # db, redis, celery, backend and frontend
just be-test             # pytest
just be-lint             # ruff check (be-fmt formats)
just be-makemigrations accounts   # always name the app
just fe-test             # Vitest
just fe-lint             # ESLint
just fe-build            # type-check and build
just fe-check-bundle     # chunk size budgets (needs a build)
just fe-e2e              # Playwright with a mocked API
just fe-e2e-static       # the same suite against the bundle that ships
just fe-e2e-models       # every model id and file resolves on the Hub (seconds)
just infra-test          # Pulumi programs, edge functions and deploy scripts
```

Real-model specs are tagged `@slow`, and each has its own recipe. `docs/guides/e2e-testing.md`
lists them. CI does not run them, so run the one for the page you changed.

## Rules that fail silently

These break with a green unit suite, or with a page that looks correct.

- **Only LOAD loads and only GENERATE runs.** Arriving on a page, choosing a model or choosing
  an input spends nothing, even when the weights are cached.
- **Use the shared plumbing.** Task hooks wrap `src/model/useModelWorker.ts`. Pages fill the four
  slots of `ModelPage`. Do not write a second pending table, backend probe or page layout.
- **Measure a download. Do not estimate it.** A new page needs a usable checkpoint under about
  500 MB. A size gate does not rescue a page whose only model is heavy.
- **A `@slow` spec asserts a known answer on a known input.** Unit tests mock the runtime, so
  they cannot catch a broken model.
- **Gate every new `/api` caller on `src/lib/features.ts`.** The static site has no
  API, so a stray `/api` call gets its HTML 404 page.
- **A dynamic `import()` splits nothing if any other module imports the target statically.**
- **WebGPU needs a secure context.** Plain HTTP reports `unsupported` on working hardware.
- **Never send user data to analytics.** Record what the app did, not what it was given.
- **UI components are Base UI, not Radix.** Use the `render` prop, not `asChild`. `ref` is a plain
  prop, so do not add `forwardRef`.
- **A new page needs more than a route:** a taxonomy entry, a copy file, a title, an edge `ROUTES`
  line and a share card (`just fe-og`). See `docs/modules/deployment.md`.

## Repo conventions

- **Docs travel with code.** Update the matching page in the same change. A module finding goes in
  `docs/modules/`, not in this file.
- **Plans are GitHub issues** with the `plan` label, never files. The template is in
  `docs/standards/documentation.md`.
- **Env files:** development uses one root `.env` for both halves. Production uses `.env.prod`,
  passed with `--env-file`. Add each new variable to the matching example file. Only `VITE_*` keys
  reach the bundle. Never `cat` the `.env`. `just env` masks the values.
- **Never delete a migration file.**
- **Keep shared infrastructure generic.** This repo began as a Django and React template.

## Git and GitHub

- The user runs all git write commands. Make the change, then give the commands.
- Work lands on `develop`. `main` is what has shipped. Do not propose a branch per issue.
- Suggest commits by path (`git commit -- <paths>`), because other sessions share this working
  tree. Reference the issue (`Closes #12`).
- Merging `develop` into `main` is a release: `git merge --no-ff develop`, whole issues only.
- Close an issue with `gh issue close` when its work is complete on `develop`. This needs no
  confirmation. Ask before `gh issue create`, `gh issue edit` and `gh pr` commands.
- Ask before `docker compose down -v`, `just down-v`, `just db-reset` or any edit to a shared
  `.env`.

The reasons, and how `.claude/settings.json` enforces part of this, are in
[`docs/guides/ai-guardrails.md`](docs/guides/ai-guardrails.md).
