# End-to-End Testing with Playwright

The frontend has two test layers. Adding a test to the wrong one is the most common mistake.

| Layer | Tool | Runs against | Answers | Lives in |
|-------|------|--------------|---------|----------|
| Unit / component | Vitest + Testing Library + MSW | happy-dom, mocked API | "Does this component render and behave?" | `frontend/src/**/*.test.tsx` |
| **End-to-end** | **Playwright** | Real Chromium/Firefox against the real Vite dev server (or the static build) | "Does a user flow work in a browser?" | `frontend/e2e/**/*.spec.ts` |

**Write a Vitest test by default.** Use Playwright only for what cannot exist in happy-dom:

- **Routing and the app shell**: TanStack Router navigation, the taxonomy-driven sidebar, browser
  back/forward, deep links.
- **Auth in a real browser**: tokens in `localStorage`, and the silent 401 refresh in
  [`src/api/client.ts`](../../frontend/src/api/client.ts).
- **WebGPU**: `navigator.gpu` only exists in a real browser.
- **Layout and browser storage**: see [Page objects](#page-objects-mirror-the-page-pattern).

---

## Running the tests

Run `just fe-e2e-install` once, after `just fe-install`. It downloads the browsers.

`just fe-e2e` starts its own Vite dev server, or reuses one from `just fe-dev`. It needs no Django
or Postgres, because the suite stubs the API at the network layer.

### The recipes

A `@slow` recipe sets `E2E_SLOW=1`, and most download real weights from Hugging Face. CI runs only
the static pass, so run the recipe for the page you changed. Sizes are WebGPU / WASM.

| Recipe | What it proves | Cost or requirement |
|---|---|---|
| **Suites and tools** | | |
| `just fe-e2e-install` | Nothing: it installs Chromium and Firefox with their system libraries | Once |
| `just fe-e2e` | The default suite, with a mocked API | No backend |
| `just fe-e2e-static` | The mocked suite against the `VITE_BACKEND=off` bundle, plus the bundle budget. This is what CI ships | Builds first |
| `just fe-e2e-full` | The suite plus `@backend` specs. It runs `be-seed-e2e` first | `just dev` running |
| `just fe-e2e-webgpu` | The `webgpu` project: each WGSL kernel against its CPU reference | A GPU, or SwiftShader (slow) |
| `just fe-e2e-ui` | Interactive Playwright UI, best for writing tests | A desktop |
| `just fe-e2e-headed` | The suite in a visible browser | A desktop |
| `just fe-e2e-report` | Opens the HTML report from the last run | A previous run |
| **Catalogue** | | |
| `just fe-e2e-models` | Every model id, dtype file, sample URL, quoted size and licence matches the Hub | `@slow`, ~45 s, network |
| **Audio** | | |
| `just fe-e2e-slow` | `audio-models.spec.ts` only: real audio models, including Whisper on known words | `@slow`, ~2.5 min |
| `just fe-e2e-enhance` | Speech enhancement improves SDR on both backends | `@slow`, ~20 s plus download. The WebGPU half skips without a device |
| `just fe-e2e-vad` | Voice activity detection finds a real speech fraction on a known clip | `@slow`, ~10 s, 2 MB |
| `just fe-e2e-asr-live` | `/asr`'s silence gate: a fake mic plays silence → JFK → silence | `@slow`, ~1 min warm |
| **Vision** | | |
| `just fe-e2e-vision` | All thirteen vision routes, each by a known answer or a measurement | `@slow`, tens of minutes cold (OWLv2 alone is ~155 MB) |
| `just fe-e2e-vision-one /pose` | One vision route, matched by path. Use it while iterating | `@slow` |
| `just fe-e2e-superres` | Swin2SR beats a bicubic baseline, by PSNR | `@slow` |
| `just fe-e2e-zeroshot` | Split-tower scoring equals the full CLIP graph. The only check on `logit_scale` | `@slow`, ~1.2 GB at fp32 |
| **Graph** | | |
| `just fe-e2e-graph` | A 200-epoch GNN run on Cora clears an accuracy floor, and depth oversmooths | `@slow`, no download, ~10 min on SwiftShader |
| `just fe-e2e-link` | Link prediction lands in an AUC **band** | `@slow`, no download |
| `just fe-e2e-graphcls` | Graph classification beats its majority baseline | `@slow`, 2 MB dataset |
| **Multimodal and robotics** | | |
| `just fe-e2e-vlm` | SmolVLM gives a known answer on a known image. The only chat-template guard | `@slow`, ~189 MB, `shader-f16` GPU |
| `just fe-e2e-videovlm` | The same for the **multi-image** template | `@slow`, minutes, `shader-f16` GPU |
| `just fe-e2e-robotics` | OWLv2 + Depth Anything rank the nearer car as nearer | `@slow`, `shader-f16` GPU |
| **Text** (all in `text-models.spec.ts`) | | |
| `just fe-e2e-text` | The whole file: all eleven NLP routes. Run it before a merge | `@slow` |
| `just fe-e2e-qa` | The answer's **character range**, not its string | `@slow`, 125 / 63 MB |
| `just fe-e2e-zeroshot-text` | A known ranking, and a template that reaches the model | `@slow`, 136 / 83 MB |
| `just fe-e2e-fillmask` | One question through two tokenizers | `@slow`, BERT 219 / 111 MB, RoBERTa 250 / 126 MB |
| `just fe-e2e-embed` | A **spread** between a paraphrase and an unrelated pair | `@slow`, 43 / 22 MB |
| `just fe-e2e-translate` | Content words, then the reverse pair on the same page | `@slow`, two loads of ~209 / ~271 MB |
| `just fe-e2e-summarize` | The summary keeps the subject and is shorter. Latency is logged, not asserted | `@slow`, 154 / 202 MB |
| `just fe-e2e-textgen` | A known continuation, and greedy twice is byte-identical | `@slow`, 273 / 365 MB |
| `just fe-e2e-rank` | The four retrieval stages disagree, in a named direction | `@slow`, 91 / 46 MB |
| **No download** (not `@slow` unless stated) | | |
| `just fe-e2e-tabular` | The model ladder beats the majority baseline, and the MLP loses to the trees | ~1.5 min, `webgpu` project |
| `just fe-e2e-forecast` | The backtest spread is wide around the single split | ~10 s |
| `just fe-e2e-rl` | `/rl` matches value iteration, and CartPole lands in a return band | Seconds |
| `just fe-e2e-discrete` | `/discrete-maths`: Petersen's diameter, C₈'s parity, no worker | Seconds |
| `just fe-e2e-cloning` | `/robotics` cloning: the failure beside its control | Seconds |
| `just fe-e2e-rl-phase0` | Benchmark: CPU vs GPU steps/s and per-step posting cost. Logged, not asserted | `@slow` |

### Running against the real backend

Specs tagged `@backend` are excluded by default. To include them:

```bash
just dev              # backend + frontend, in one terminal
just fe-e2e-full      # seeds e2e@example.com, sets E2E_BACKEND=1, runs everything
```

`just be-seed-e2e` creates or resets the user. It refuses to run when `DEBUG=False`, so it can never
create a known-password account in production. Override the credentials with `E2E_USER_EMAIL` and
`E2E_USER_PASSWORD`.

- `auth.spec.ts` drives the real login form against the real API.
- `authenticated.spec.ts` starts signed in, with
  `test.use({ storageState: "e2e/.auth/user.json" })`. The `setup` project logs in once and saves
  that file. `e2e/.auth/` is gitignored, and a missing file never breaks `just fe-e2e`.

### Running against the shipped static build

The static deploy (#57, [deployment.md §10](./deployment.md)) ships a `VITE_BACKEND=off` build. CI's
`e2e-static` job tests **that artifact**, so the deployed bytes are the tested bytes. `E2E_STATIC=1`
serves the build with `vite preview` on port **5181** and never reuses a running server. Otherwise a
dev server left running would be tested in its place, and pass. `E2E_DIST` names a build directory
other than `dist`.

Two tags exclude a spec from this pass:

- **`@api`**: UI the static build removes (sign-in, the registry catalogue, the landing page). Use
  it only when the page does not exist without a backend, not to hide a static-pass failure.
- **`@devserver`**: specs that import app modules by source URL
  (`load("/src/webgpu/gnnRuntime.ts")`). Only the dev server serves `/src/`.
  `infra/workflow.test.ts` fails on a spec that loads `/src/` without the tag.

Four specs run **only** under `E2E_STATIC`:

| Spec | Asserts |
|---|---|
| `static-build.spec.ts` | No page requests `/api`, even with a stale token in storage. CloudFront answers a stray `/api` call with a 200 and `index.html`, so only the request log is evidence |
| `code-splitting.spec.ts` (#66) | Every sitemap URL, deep-loaded, fetches the chunks its HTML preloads (200) and renders into `<main>`. A missing chunk leaves the shell with an empty content area and no error |
| `seo.spec.ts` (#63–#65) | Every sitemap URL, fetched without JavaScript, has its own title, canonical and `<h1>`. The head follows client navigation. An unknown path is a real **404** that renders the not-found page and drops its `noindex` once you click through |
| `analytics.spec.ts` (#60) | A typed sentence and a fitted CSV appear in **no decoded payload**. It also needs `E2E_ANALYTICS`, a build with a PostHog key. See [analytics.md §6](../explanations/analytics.md) |

`vite preview` mirrors the edge (`scripts/seoPages.ts`): it serves each route its own file, and
`404.html` with a 404. The edge's 301s are pinned in `infra/`. `just fe-e2e-static` builds with a
throwaway `phc_` key. CI sets `E2E_ANALYTICS` when the repository variable exists.

**`/ingest` is always intercepted.** The base fixture installs `e2e/fixtures/ingest.ts` on every page
before navigation. It answers `/ingest/**` with a local 200 and decodes the body into the `ingest`
fixture, so no spec reaches PostHog. Two traps make a privacy assertion pass on nothing:

- The SDK **gzips without a `compression` parameter**. The decoder sniffs the magic number.
- PostHog **drops headless browsers as bots** (`HeadlessChrome` in the user agent or brand, or
  `navigator.webdriver`). A spec that wants events must look like a browser, as `analytics.spec.ts`
  does. Assert that the payload is non-empty before you assert what is absent.

---

## What a `@slow` spec must assert

Unit tests mock the network and the runtime, and the mocked E2E run loads no weights. These bugs
shipped past a green suite:

- Every ASR model failed to open a session on the WASM fallback (a quantized decoder hit an ONNX
  Runtime bug).
- Two classification models pointed at Hugging Face repos that do not exist, so the Hub answered 401.
- `onnx-community/mobilenetv4_conv_small` at q8 **ran and was wrong**: it labels a tiger
  "sidewinder, horned rattlesnake" at 44%, where fp32 says "tiger" at 62%.
- `/token-classification` marked nothing, because Transformers.js 4.2.0 declares `start`/`end` and
  never fills them. The unit mock supplied offsets that the real pipeline does not produce.

**Find the assertion that a broken build fails and a working one passes, and use nothing weaker.**
"A result appeared" and a row count are not enough. Assert a known answer on a known input.

**Ask which direction the silent failure moves the number.**

| Shape | Use it when | Example |
|---|---|---|
| Known answer | The failure is a plausible wrong answer | Whisper gets the JFK words, the tiger is a tiger |
| Floor | The bug makes the number worse | `fe-e2e-graph` |
| Band | The bug makes it **better** | `fe-e2e-link`: AUC above 0.85 and below 0.985, because leakage pushes it to ~0.99 |
| Above the null model | The class prior is easy to learn | `fe-e2e-graphcls`: PROTEINS is 663/450, so ignoring the input scores 0.598. Read both numbers off the page, which also proves the baseline is on screen |
| Failure beside its control | A broken setup also fails | `fe-e2e-cloning`: at one seed the both-ways policy collides **and** the one-way policy reaches |
| An absence | A refactor can undo a decision invisibly | No request leaves the dev server, and zero `Worker` constructions |

If a correct number looks wrong, check the copy that explains it. MASE on `/time-series-forecasting`
scores about 3.0 for a correct naive forecast at horizon 14, because its denominator is a one-step
error. The page's note is horizon-aware, and a unit test pins that.

Do not assert a property the model does not promise. The reverse-frames toggle, the text-generation
comparison and the FinBERT head-to-head are checked to be **real second runs**, not to give
different answers.

### Vision routes

| Route | The property, and the bug it catches |
|---|---|
| `/zero-shot-object-detection` | A phrase in the picture finds boxes, and an absent one finds none. Only an absent phrase catches a detector that boxes everything |
| `/image-features` | An animal's nearest neighbour is an animal. A mis-pooled or unnormalised vector destroys the ordering but still fills the list |
| `/mask-generation` | The mask **covers 3–95%** of the frame. A wrong point-coordinate space gives one of the two degenerate masks |
| `/pose` | The nose is **above** the ankles. The processor does not add the crop origin back, so without our fix the skeleton floats beside the person |
| `/video-classification` | The pooled verdict names the true label over a distractor, and moving the pooling window makes no Hub request |
| `/background-removal` | The matte covers a **plausible fraction** of the frame (5–85%). Broken preprocessing gives 0% or 100%, and both render perfectly |
| `/super-resolution` | **PSNR against a ground truth the spec builds**, above a bicubic resize. A mis-assembled upscale is perfectly sharp |
| `/image-to-3d` | The point count tracks the stride, and moving either slider makes no Hub request |

- **Build a ground truth when none is bundled.** `/super-resolution` crops a sample, halves it in the
  page, uploads it with `setInputFiles({ buffer })`, and scores the 2x output against the crop.
- **Match the sample to the model.** `/background-removal` measured 0.2% coverage on a car, because
  MODNet is a *portrait* model and returns a near-empty matte on anything else. Hence
  `PORTRAIT_SAMPLES`.

### Text routes

| Route | The property, and the bug it catches |
|---|---|
| `/text-classification` | A known label on a known sentence, **over 0.9**. A broken tokenizer also produces a ranked list. The head-to-head is pinned by structure: SST-2 has two classes, FinBERT three |
| `/token-classification` | The marked **characters**: `PER` is `Priya Raman` and not `P`, no span starts with `##`, and redaction keeps `Siemens` and `flew from`. A count passes while every mark is off by a subword |
| `/question-answering` | `data-start=30`, `data-end=44`. A string check passes on the *second* mention of a name. A second test pins the span whose decode (`general - purpose compute shaders`) is not in the passage, where `context.indexOf(answer)` returns -1. A third pins that the model answers an unanswerable question |
| `/zero-shot-classification` | A known ranking, then the same premise under a bare `{}` template with scores that *move*. Identical scores mean the pipeline applied its own default. Single-label scores sum to 1, and multi-label ones do not |
| `/fill-mask` | *paris* on BERT **and on RoBERTa**, never on DistilBERT (which answers marseille). **The RoBERTa half is the test**: its mask is `<mask>`, so a hard-coded `[MASK]` fails there. `The CAPITAL of France is paris.` proves the page slices the user's string |
| `/text-features`, `/sentence-similarity` | A **gap** between a paraphrase and an unrelated pair. Wrong pooling collapses every cosine near 0.9, which passes a threshold. Truncated vectors still read `1.000` |
| `/translation` | Content words, then the **reverse pair**. A direction is a checkpoint, so a control that changed only the label keeps translating the old way |
| `/summarization` | The subject survives and the summary is shorter. A seq2seq can echo its input |
| `/text-generation` | **Greedy twice is byte-identical**. Only this proves the decoding parameters reach the model |
| `/text-ranking` | BM25 does **not** find the planted answer, and the dense and reranked stages do. Otherwise one list drawn four times passes |

### Vision-language routes

A wrong chat template (a missing image slot or generation prompt) raises no error. It gives a fluent
sentence that does not answer the question. So `fe-e2e-vlm` asserts "tiger" for the tiger sample, and
then that changing the *question* changes the answer.

- `/visual-question-answering`: the terse toggle must give a materially shorter answer to the same
  question. The terse cap is 16 tokens, not 1, so a toggle wired to nothing still fails.
- `fe-e2e-videovlm` is the **only** guard on the multi-image template. N frames fill N
  `{ type: "image" }` slots by position, and a mismatch answers fluently about the wrong pictures.
- Both live in `e2e/specs/webgpu/`, because the catalogue entries declare `backends: ["webgpu"]`.
  SwiftShader is not a substitute: it has no `shader-f16`, and it is too slow for the decoder.

### Speech enhancement (`/audio-to-audio`)

The DSP is ours, and wrong DSP gives plausible audio. `e2e/utils/enhance.ts` runs the real graph over
a synthetic noisy clip and asserts that scale-invariant SDR improves by at least 6 dB. It drives the
modules through `page.evaluate` (`import("/src/audio/enhance/session.ts")`), because the route has no
way to read samples back. The WebGPU half is `webgpu/enhance.spec.ts`.

### A live microphone, with a known take

`asr-live.spec.ts` is the only spec that drives `/asr`'s **live** loop. Chromium plays a WAV as the
microphone (`--use-fake-device-for-media-stream --use-file-for-fake-audio-capture=<file>%noloop`, plus
`--use-fake-ui-for-media-stream` to skip the permission prompt).

- **The file is read at launch.** The spec builds it first (`e2e/utils/wav.ts`, from `jfk.wav`) and
  launches its own browser through the `playwright` fixture. `test.use({ launchOptions })` cannot
  work, because the path must exist before any test code runs.
- **`%noloop`** plays the take once and then delivers silence. Without it the clip repeats.
- It asserts what the page shows ("no speech — skipped N updates", the words, the line again, the
  final transcript). It does not count worker requests, because a slow machine drops updates anyway.

### Pages that train in the tab

- **`fe-e2e-tabular`** runs in the `webgpu` project, because the logistic, MLP, ridge and quantile
  rungs are real WGSL. It also pins two claims the page makes in words: the neural network and the
  linear floor both lose to boosting. It asserts that choosing a dataset makes no request off the
  dev server.
- **`fe-e2e-forecast`** asserts `max > 1.5 × min` across the windows. "The single split lies inside
  the range" is true by construction, because that split *is* the last rolling origin. Measured on
  the airline sample: single 47.8 against 12.6–53.1.
- **`fe-e2e-rl`** asserts that the arrow in cell 14 points right, read from `policy-grid` (the table
  as text), and that 11 of 11 cells agree with value iteration. A wrong Bellman update still finds
  the goal on a 4×4 grid. REINFORCE at seed 1 must land between 150 and 490: a random policy balances
  ~22 steps, and a too-lenient termination pins every run at the 500 cap. Actor-Critic is not asserted
  to win.
- **`fe-e2e-rl`, `fe-e2e-discrete` and `fe-e2e-cloning`** run in `just fe-e2e`. Nothing downloads, and
  choosing an environment, algorithm, hyperparameter or demonstration set trains nothing.
- **`rl-phase0.spec.ts`** imports the app's modules (`import("/src/rl/qLearning.ts")` inside
  `page.evaluate`). Hold the path in a variable, or the type-check tries to resolve it. With no
  `/dev/dri` its GPU column measures SwiftShader, so the spec prints the adapter.
- **`fe-e2e-graph`** is slow because of real training (about 3 minutes a run on SwiftShader, and the
  depth sweep does two). Its kernel cross-check is in `just fe-e2e-webgpu` and takes seconds.
- **`fe-e2e-graphcls`** also asserts that nothing reaches `huggingface.co` before the button.
- **A control that re-derives gets an assertion too.** The threshold slider must change the confusion
  matrix while the `model-ready` line (fit duration and row count) does not move.

### `model-ids.spec.ts`

It imports the catalogue modules and checks, for every modality:

1. **Every id resolves** on the Hub API. A pose entry is a *pair*, so its two halves are checked.
2. **Every entry publishes the dtype its backend asks for**, against the files it downloads
   (`VisionModel.graphs`). CLIP as a feature extractor loads `vision_model.onnx`, SAM ships two graphs
   and a VLM three. A check hard-coded to `onnx/model.onnx` would look at the wrong file and pass.
3. **Every bundled sample and gallery picture resolves.** The unit suite mocks `fromUrl` away.
4. **Every licence still matches its model card** (#62). It re-reads the card's `license:` field (the
   upstream's, for a mirror) and compares it with `MODEL_LICENCES`.

It also re-checks the quoted VLM and text download sizes, and each embedding entry's pooling.

Add a new catalogue module, and any new sample list, to its imports in the same commit as the page.

---

## Layout

```
frontend/
  playwright.config.ts     # projects, webServer, the HTTPS workaround
  tsconfig.e2e.json        # type-checks e2e/ under `npm run build`
  e2e/
    fixtures/
      base.ts              # the extended `test`: import from here, not @playwright/test
      mockApi.ts           # network-level Django stub
      ingest.ts            # answers and decodes /ingest
      webgpu.ts            # GPU probe + a way to hide navigator.gpu
      paths.ts             # absolute AUTH_FILE
    pages/                 # ModelPage (the four-slot base), AudioPage, TensorPage, AppShell, LoginPage
    specs/
      global.setup.ts      # logs in once, saves storage state for @backend specs
      model-page.spec.ts   # the four-slot contract + the arrangement (§4a geometry)
      audio | vision | multimodal | text .spec.ts   # weights blocked: fast, default run
      audio-models | vision-models | text-models .spec.ts   # @slow: real weights, real sessions
      model-ids.spec.ts    # @slow, seconds
      legal.spec.ts        # legal pages: deep links, footer, no off-origin request, notices file
      webgpu/              # the `webgpu` project only
    utils/
      enhance.ts           # in-page enhancement run + SDR measurement
      wav.ts               # builds the fake-microphone take
```

### Page objects mirror the page pattern

Every task route renders the same four slots
([`model-page-pattern.md`](../standards/model-page-pattern.md)). `ModelPageObject` holds what is true
of all of them:

- Locators: `slots`, `slot(n)`, `outputPanel`, `emptyOutput`, `runningOutput`, `error`,
  `button(name)`, `loadProgress`, `cancelLoad`, `cachedBadge(id)`, `loadButton`, `retryButton`,
  `sizeNote`.
- Verbs: `load()`, `waitForReady()`, `backend()`, `blockModelDownloads()` and **`run(name)`**. `run()`
  waits for the trigger to be *enabled*, because it exists from the first render.

`AudioPage` adds only the audio status strings. `TensorPage` adds matrix operands and result readback.
Put a verb on the base unless it is specific to one modality.

Scope locators to `page.locator("main")`. The sidebar's "Computer Vision" button matches a `/^Compute/`
locator.

**Browser storage is asserted here**, because Cache Storage and `localStorage` are real
([`model-page-pattern.md` §5b](../standards/model-page-pattern.md)). `model-page.spec.ts` checks that a
reload keeps the selected model and downloads nothing, **even with a seeded `transformers-cache` entry**
and a stale `autoResume` key from an older build. To keep a load in flight, route the Hub to a handler
that never responds. Aborting goes straight to an error state.

**Layout is asserted here, and only here.** happy-dom returns zeroes from `getBoundingClientRect()`.
`model-page.spec.ts` checks the §4a arrangement:

- At 1440×900, INPUT and OUTPUT are side by side and aligned, with OUTPUT above the fold.
- At 1000×800, the setup strip is above the work columns.
- At 375×812, four bands stack in order.
- There is no horizontal overflow, and no chasm between a short input and its transport row.

**Rules for a task page spec:**

1. **Nothing downloads on navigation.** Press Load like a user: `await audio.load()`. A spec about the
   shell should not.
2. **Nothing runs on an input.** Press the trigger: `await model.run(/^Classify$/)`. Also write the
   mirror spec: pick an input while `ready` and assert that `emptyOutput` is **still** visible.
3. **Assert on a UI signal, not on the request list.** The worker spawn and the first fetch are
   async. Wait for the error or the ready line, then check the requests.

**Import `test` and `expect` from `../fixtures/base`**, never from `@playwright/test`. Shared response
bodies live in [`src/test/fixtures/models.ts`](../../frontend/src/test/fixtures/models.ts). The MSW
handlers and the Playwright mock both import them, so they cannot drift apart.

---

## Three projects

| Project | Browser | What it runs |
|---------|---------|--------------|
| `chromium` | Desktop Chrome | The full functional suite |
| `firefox` | Desktop Firefox | The `@smoke` subset only |
| `webgpu` | Chromium + GPU flags | `e2e/specs/webgpu/` only |

---

## Gotchas

### The dev server is HTTPS with a self-signed cert

[`vite.config.ts`](../../frontend/vite.config.ts) uses `@vitejs/plugin-basic-ssl`, because
`navigator.gpu` needs a **secure context**. The config sets `ignoreHTTPSErrors: true` in **two** places:
`use` and `webServer`. Without the second, Playwright hangs for 120s on a server it can reach.

### Never route on a `**/api/**` glob

It also matches the dev server's module URLs (`/src/api/client.ts`), so the app never boots. Match on
the pathname, as `installMockApi` does:

```ts
await page.route((url) => url.pathname.startsWith("/api/"), handler)
```

### The dev server sometimes serves a page that never mounts

Vite can reload the page (`main.tsx?t=…`) while it re-optimises dependencies, which leaves an empty
`#root`. It made roughly one navigation in four fail. A production build does not do this.
`e2e/fixtures/base.ts` wraps `page.goto` to check that the app mounted, and reloads if not. A spec that
imports `test` from `@playwright/test` gets the unwrapped `page` and will flake.

### Vitest would otherwise swallow the E2E specs

Vitest's default glob matches `**/*.spec.ts`. The `test.include`/`test.exclude` block in
`vite.config.ts` pins it to `src/`. **If you change that block, run `just fe-test` and check that the
test count is unchanged.**

### The UI is Base UI, not Radix

There are no `data-state` conventions to select on. Prefer `getByRole` and `getByLabel`. `CardTitle`
renders a `<div data-slot="card-title">`, **not** a heading, so `getByRole("heading")` does not find it.

### Native form validation beats Zod in a real browser

The login email field is `type="email"`, so the browser rejects a malformed address before
react-hook-form runs, and the Zod message never renders. Assert on `validity.valid` in E2E. Leave the
Zod message to the unit tests, because happy-dom does no constraint validation.

### WebGPU needs a real Chrome — and the probe needs a real origin

- Playwright's default headless build has **no** `navigator.gpu`, so the `webgpu` project uses
  `channel: "chromium"`.
- It also passes `--enable-unsafe-swiftshader`. A machine with no `/dev/dri` then falls back to a
  software rasteriser that is slow but **numerically real**, so kernel specs run on a CI runner too.
- **The probe must run on a served origin.** `about:blank` is not a secure context. A probe there
  always answers `unsupported` and silently skips every WebGPU spec, so the `webgpuStatus` fixture
  navigates to the app first.
- Check that a new kernel spec **runs**. A skip and a pass look alike in a green summary:

```ts
test.skip(webgpuStatus !== "ready", `No GPU device (status: ${webgpuStatus}).`)
```

The **degradation** specs do *not* skip. They set `navigator.gpu` to `undefined` with
`page.addInitScript` and assert that the UI reports the unsupported state.

Firefox needs `dom.webgpu.enabled` on Linux/macOS. The config sets it through `firefoxUserPrefs`.

### Blocking a model download needs a URL predicate, not a glob

```ts
await page.route(
  (url) => url.hostname.endsWith("huggingface.co"),
  (route) => route.abort(),
);
```

With the Hub blocked the load must fail visibly and not spin forever. `audio.spec.ts` asserts that.

### Always run Playwright from `frontend/`

From the repo root, collection fails with *"did not expect test() to be called here"*, because `npx`
resolves a different `@playwright/test`. Every `just` recipe and npm script does the `cd`.

Paths in the config and specs resolve against the **working directory**. For a new file path, derive an
absolute one from `import.meta.url`, as `e2e/fixtures/paths.ts` does. `__dirname` is undefined, because
these load as ESM.

### Firefox needs a system library on Linux

`just fe-e2e-install` passes `--with-deps`, which installs it. Without that flag Firefox fails to launch
and asks for `sudo apt-get install libgtk-3-0t64`.

---

## Writing a good spec

- **No `waitForTimeout`.** Wait on locators, because `expect()` retries. Use `expect.poll()` for values
  read through `evaluate`.
- **No order dependence.** `fullyParallel` is on.
- **Mock or await every network call you care about.** `installMockApi` returns 501 for unmodelled
  endpoints, so a new API call shows up as a failure.
- **A new spec must pass three consecutive runs** before you land it.
- **Known-issue allowlists name the file to fix.** `KNOWN_CONSOLE_ISSUES` in `smoke.spec.ts` should
  shrink over time.

## Debugging a failure

```bash
just fe-e2e-report                       # HTML report: screenshots + video
npx playwright show-trace test-results/<dir>/trace.zip
npx playwright test --project=chromium -g "part of the test name" --headed --debug
```

Traces are captured on first retry, screenshots and video on failure.
