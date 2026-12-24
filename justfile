# Django + React Monorepo — Justfile
# Run `just` or `just --list` to see all available commands.

set dotenv-load := false

# Clear any shell-activated virtualenv so uv uses the project's own .venv
# (avoids "VIRTUAL_ENV does not match project environment path" warning)

export VIRTUAL_ENV := ""

# ── Default ────────────────────────────────────────────────────────────────────

# Show available commands
default:
    @just --list

# ── Docker ─────────────────────────────────────────────────────────────────────

# Start all services (db, backend, frontend)
up:
    docker compose up

# Start all services in the background
up-d:
    docker compose up -d

# Stop all services
down:
    docker compose down

# Stop all services and remove volumes
down-v:
    docker compose down -v

# Rebuild all images
build:
    docker compose build

# Rebuild a specific service: just build-svc backend
build-svc svc:
    docker compose build {{ svc }}

# Tail logs for all services
logs:
    docker compose logs -f

# Tail logs for a specific service: just logs-svc backend
logs-svc svc:
    docker compose logs -f {{ svc }}

# ── Production ─────────────────────────────────────────────────────────────────
# These drive docker-compose.prod.yml with `.env.prod` — copy .env.prod.example
# and fill it in. Always through `prod_compose`: plain `docker compose` would read
# the root `.env`, which is the *development* file (#61). See
# docs/guides/deployment.md.
prod_compose := "docker compose --env-file .env.prod -f docker-compose.prod.yml"

# Build and start the production stack (Caddy + nginx + gunicorn + Celery)
up-prod:
    {{ prod_compose }} up -d --build

# Stop the production stack (volumes are kept)
down-prod:
    {{ prod_compose }} down

# Tail production logs
logs-prod:
    {{ prod_compose }} logs -f

# Pull code, rebuild and restart — the routine deploy
deploy:
    git pull --ff-only
    {{ prod_compose }} up -d --build
    {{ prod_compose }} ps

# Check the production config without starting anything
prod-config:
    {{ prod_compose }} config

# Generate a value for SECRET_KEY
secret-key:
    @cd backend && uv run python -c "from django.core.management.utils import get_random_secret_key as k; print(k())"

# Django's deployment checklist, under production settings
be-check-deploy:
    cd backend && uv run python manage.py check --deploy

# Open a shell in the running production backend
prod-shell:
    {{ prod_compose }} exec backend python manage.py shell

# Back up the production database to ./backups/
prod-backup:
    mkdir -p backups
    # Single quotes on purpose: POSTGRES_USER/DB are expanded by the shell
    # *inside* the db container (the postgres image sets both). This justfile
    # sets `dotenv-load := false`, so on the host they would be empty.
    {{ prod_compose }} exec -T db \
        sh -c 'pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB"' \
        | gzip > "backups/$(date +%Y%m%d-%H%M%S).sql.gz"
    @ls -lh backups | tail -1

# ── Static deploy (S3 + CloudFront, #57) ───────────────────────────────────────
# The backend-free frontend at playground.benedictthekkel.com. Needs the Pulumi
# CLI, AWS credentials and PULUMI_CONFIG_PASSPHRASE. CI does infra-up +
# deploy-frontend on every push to main; these are for the first deploy and for
# looking. See docs/guides/deployment.md §8.

# Uses the PERSONAL key (POSTHOG_ALL_ACCESS in the root .env): run it yourself, locally,
# never in CI. Idempotent. See docs/explanations/analytics.md.
# One-time PostHog setup (#60): find/create the project (or --project <id>), set privacy options, print the phc_ key
posthog-setup *args:
    node scripts/posthog-setup.mjs {{ args }}

# Install the infra dependencies (Pulumi programs + their tests)
infra-install:
    cd infra && npm ci

# Unit-test the infra: IAM policies + wiring, the site stack (mocks), SPA rewrite + /ingest strip, upload + smoke + posthog-setup scripts (stubbed), ci.yml
infra-test:
    cd infra && npx tsc --noEmit && npx vitest run

# Apply the one-time CI identity (OIDC roles). Admin credentials, run locally — never from CI
infra-bootstrap:
    cd infra/bootstrap && pulumi up --stack production

# Show what `infra-up` would change, with drift from a refresh
infra-preview:
    cd infra/site && pulumi preview --stack production --refresh --diff

# Apply the site stack (bucket, CloudFront, certificate; DNS is on Cloudflare, by hand)
infra-up:
    cd infra/site && pulumi up --stack production

# Build the static bundle and upload it in cache-safe order, then smoke-test the live site
deploy-frontend:
    cd frontend && VITE_BACKEND=off npm run build
    scripts/deploy-frontend.sh frontend/dist
    scripts/smoke-frontend.sh https://playground.benedictthekkel.com frontend/dist

# ── Backend ────────────────────────────────────────────────────────────────────

# Install backend dependencies (uv)
be-install:
    cd backend && uv sync --group dev

# Run the Django dev server locally
be-dev: be-makemigrations be-migrate
    cd backend && uv run python manage.py runserver 0.0.0.0:8006

# Apply database migrations
be-migrate:
    cd backend && uv run python manage.py migrate

# Create new migrations after model changes
be-makemigrations app="":
    cd backend && uv run python manage.py makemigrations {{ app }}

# Show pending migrations
be-showmigrations:
    cd backend && uv run python manage.py showmigrations

# Open the Django shell
be-shell:
    cd backend && uv run python manage.py shell

# Create a Django superuser
be-superuser:
    cd backend && uv run python manage.py createsuperuser --noinput

# Create/reset the user the Playwright E2E suite signs in as (dev only)
be-seed-e2e:
    cd backend && uv run python manage.py seed_e2e_user

# Collect static files
be-collectstatic:
    cd backend && uv run python manage.py collectstatic --noinput

# Run backend test suite
be-test:
    cd backend && uv run pytest

# Run backend tests with coverage
be-test-cov:
    cd backend && uv run pytest --cov=apps --cov-report=term-missing

# Lint backend code (ruff, if available)
be-lint:
    cd backend && uv run ruff check .

# Format backend code (ruff, if available)
be-fmt:
    cd backend && uv run ruff format .

# Create a new Django app: just be-startapp myapp
be-startapp name:
    mkdir -p backend/apps/{{ name }}
    cd backend && uv run python manage.py startapp {{ name }} apps/{{ name }}

# ── Frontend ───────────────────────────────────────────────────────────────────

# Install frontend dependencies
fe-install:
    cd frontend && npm install

# Run the Vite dev server locally
fe-dev:
    cd frontend && npm run dev -- --host 0.0.0.0 --port 5180

# Build the frontend for production
fe-build:
    cd frontend && npm run build

# Check the entry chunk against its size budget (needs a build first)
fe-check-bundle:
    cd frontend && npm run check:bundle

# Regenerate the raster brand assets from public/favicon.svg
fe-icons:
    cd frontend && npm run icons

# Render each page's share card (public/og/) and the site card — after adding a page (#72)
fe-og:
    cd frontend && npm run og

# Preview the production build
fe-preview:
    cd frontend && npm run preview

# Lint frontend code
fe-lint:
    cd frontend && npm run lint

# Run frontend tests
fe-test:
    cd frontend && npm test

# Run frontend tests in watch mode with Vitest UI
fe-test-ui:
    cd frontend && npm run test:ui

# Install the Playwright browsers (run once after fe-install)
fe-e2e-install:
    cd frontend && npx playwright install --with-deps chromium firefox

# Run the Playwright end-to-end tests (mocked API — no backend needed)
fe-e2e:
    cd frontend && npm run test:e2e

# Build the static bundle (VITE_BACKEND=off) and run the mocked suite against it — what CI ships.
# Built with a throwaway analytics key so the analytics-on path is tested too (#60); the
# fixture answers /ingest locally, so nothing reaches PostHog.
fe-e2e-static:
    cd frontend && VITE_BACKEND=off VITE_POSTHOG_KEY=phc_e2e_local_throwaway npm run build && npm run check:bundle && E2E_STATIC=1 E2E_ANALYTICS=1 npx playwright test

# Run E2E tests against the real Django API (needs `just dev` + `just be-seed-e2e`)
fe-e2e-full: be-seed-e2e
    cd frontend && E2E_BACKEND=1 npm run test:e2e

# Run the @slow E2E specs: real model downloads + real ONNX sessions (minutes)
fe-e2e-slow:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 audio-models.spec.ts

# Run the @slow speech-enhancement specs (DeepFilterNet3). The WebGPU half runs
# in the `webgpu` project and skips itself on a machine with no GPU device.
fe-e2e-enhance:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --project=webgpu --workers=1 --grep "speech enhancement"

# Run the @slow /graph specs: a real 200-epoch GNN training run on Cora, pinned
# by an accuracy floor, plus the depth sweep that measures oversmoothing. Nothing
# is downloaded — the dataset is bundled — but on SwiftShader budget ~10 minutes.
fe-e2e-graph:
    cd frontend && E2E_SLOW=1 npx playwright test --project=webgpu --workers=1 webgpu/graph.spec.ts

# Rebuild the bundled Cora dataset from the LINQS release (needs curl + tar).
# Only needed to change the binary format; the dataset itself has not moved.
fe-data-cora:
    cd frontend && node scripts/prepare-cora.mjs

# Run the @slow voice-activity-detection specs (Silero VAD, ~2 MB, seconds)
fe-e2e-vad:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --grep "voice activity detection"

# Run the @slow live-ASR silence-gate spec: real Whisper-base, and Chromium's fake
# mic playing silence → JFK → silence. Asserts the page skips the silent updates
# and still transcribes the speech (~1 min warm)
fe-e2e-asr-live:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium asr-live.spec.ts

# Run the @slow vision specs: real loads of MobileNetV4, Depth Anything V2,
# D-FINE nano, SegFormer-B0, CLIP, OWLv2, DINOv2, SlimSAM, the D-FINE+ViTPose
# pair, and the Wave 3 carve-outs (MODNet, Swin2SR, depth-to-point-cloud), each
# asserting a known answer or a real measurement on a known input. OWLv2 alone is
# ~155 MB, so budget tens of minutes on a cold cache. The Florence-2 half runs in
# the `webgpu` project and skips itself on a machine with no GPU device.
fe-e2e-vision:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --project=webgpu --workers=1 vision-models.spec.ts

# Run the @slow super-resolution spec on its own: a real Swin2SR load, a real
# tiled upscale, and the measurement that separates a working reconstruction
# from a mis-assembled one — the model's output, downscaled by 2, must differ
# materially from the bicubic baseline rather than matching it.
#
# **This is also the spec that decides `SUPER_RES_MODELS[0].dtypes`.** WASM is
# pinned to fp32 as a precaution (super-resolution is dense regression, where
# int8 error lands straight in the picture). If q8 clears this bar, drop the
# override — it costs 31 MB of download.
fe-e2e-superres:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 --grep "super-resolution"

# Run one @slow vision route at a time — the whole file is tens of minutes cold.
#   just fe-e2e-vision-one /mask-generation
fe-e2e-vision-one route:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --project=webgpu --workers=1 vision-models.spec.ts --grep "{{route}}"

# Run the @slow zero-shot parity spec: the split-tower path (which caches the
# label embeddings) scored against the full CLIP graph on the same image. The
# only check that can catch a wrong `logit_scale` — see vision/zeroshot/scoring.ts
# Runs at fp32 on purpose (~1.2 GB, minutes on a cold cache): at q8 the two paths
# are separately quantized exports and the comparison measures the quantizer.
fe-e2e-zeroshot:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 zero-shot-parity.spec.ts

# Run the @slow link-prediction spec: a real GCN encoder trained on a Cora with
# 10% of its citations removed, pinned by an AUC **band**. A floor alone would
# pass with the bug this page can actually have — leakage makes the number go up.
fe-e2e-link:
    cd frontend && E2E_SLOW=1 npx playwright test --project=webgpu --workers=1 link-prediction.spec.ts

# Run the @slow graph-classification spec: a real GCN over 1113 protein graphs,
# pinned **above the majority baseline**. PROTEINS is 663/450, so a model that
# ignores the molecule scores 0.598 — "above chance" would pass with it broken.
fe-e2e-graphcls:
    cd frontend && E2E_SLOW=1 npx playwright test --project=webgpu --workers=1 graph-classification.spec.ts

# Run the @slow VLM spec: a real SmolVLM-256M load (~189 MB at q4f16) and a real
# generation, asserting a **known answer on a known image**.
#
# This is the only test that can catch a broken chat template, which is this
# page's characteristic failure — the unit suite mocks the worker away and a
# mocked E2E run never loads weights, so both stay green while the model is
# prompted with a string it has never seen. The symptom is not an error: it is a
# fluent, confident sentence that does not answer the question. "Some text
# appeared" would pass straight through it.
#
# WebGPU only, by catalogue declaration — an autoregressive decoder on WASM is
# seconds per token, so the picker disables the row and there is nothing to run.
fe-e2e-vlm:
    cd frontend && E2E_SLOW=1 npx playwright test --project=webgpu --workers=1 webgpu/vlm.spec.ts

# @slow: a real SmolVLM2-Video load and generation — the only guard on the
# *multi-image* chat template, and the only place the reverse-frames toggle is
# shown to be a real second inference rather than a re-render.
#
# N frames means N `{ type: "image" }` slots filled positionally from the image
# list; one short, or the two out of step, and the model answers fluently about
# the wrong pictures with no error anywhere. Hence a known answer about a known
# clip. Four frames of image tokens through a 256M decoder is the slowest run in
# the app, so this is minutes rather than seconds.
#
# Needs a GPU with shader-f16 (it skips without one), same as fe-e2e-vlm.
fe-e2e-videovlm:
    cd frontend && E2E_SLOW=1 npx playwright test --project=webgpu --workers=1 webgpu/video-vlm.spec.ts

# Run the @slow text spec: a real DistilBERT SST-2 load (~128 MB on WebGPU /
# 68 MB on WASM) and a real classification, asserting a **known label on a known
# sentence** rather than "a ranked list appeared" — the latter is exactly what a
# model with a broken tokenizer also produces.
#
# The second test loads FinBERT alongside it and pins the head-to-head
# structurally: SST-2's head has two classes and FinBERT's has three, so a
# comparison that quietly renders one model's answer twice cannot pass.
fe-e2e-text:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts

# Run only the @slow fill-mask specs: two real loads (BERT base, 219 MB on
# WebGPU / 111 MB on WASM, then RoBERTa base at 250 / 126) asking the same
# question through two different tokenizers.
#
# **The RoBERTa half is the test.** Its mask is `<mask>`, not `[MASK]`, so a
# page that hard-codes the literal passes the BERT test and fails this one —
# loudly, because `FillMaskPipeline` looks `mask_token_id` up in the token ids
# and raises "Mask token (<mask>) not found in text.". Both halves assert the
# *word* (paris) rather than "a ranked list appeared".
fe-e2e-fillmask:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "fill-mask"

# Run only the @slow question-answering specs: a real DistilBERT-SQuAD load
# (~125 MB on WebGPU / 63 MB on WASM) and real extractive answers.
#
# **The assertion is a character range, not a string**, and that is the whole
# reason the spec is worth its minutes. "A span appeared" passes while the
# token->character alignment is off by one; "the span reads Gustave Eiffel"
# passes while it marks the *second* mention of a name. Only the offsets pin it.
#
# The second test is the one that justifies `text/offsets.ts` existing at all:
# the model's own decode of that answer is `general - purpose compute shaders`,
# which does not occur in the passage, so the obvious shortcut — searching the
# passage for the answer string — highlights nothing. The third asserts that the
# model answers a question its passage cannot answer, which is the page's
# subject rather than a failure.
fe-e2e-qa:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "question answering"

# Run the @slow zero-shot spec on its own: a real DeBERTa-v3-xsmall load
# (~136 MB on WebGPU / 83 MB on WASM) and real entailment runs.
#
# Three things only a real model can check, and every one of them produces a
# plausible-looking page when it is broken:
#
#   * a **known ranking on a known sentence** — a billing complaint must put
#     `billing` first against labels the model has never been trained on;
#   * that the **hypothesis template reaches the model** — two different
#     templates producing identical scores is exactly what a page that lets the
#     pipeline apply its own default looks like, and nothing else can catch it;
#   * that **multi-label is a second inference**, not a re-derivation: the
#     single-label scores sum to 1 and the multi-label ones do not.
#
# It is one forward pass per label, so a three-label run is three inferences.
fe-e2e-zeroshot-text:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "zero-shot"

# Run only the @slow translation specs: two real Marian loads (~209 MB each on
# WebGPU, ~271 MB on WASM) in one run, and real translations both ways.
#
# Asserted on **content words, not an exact string** — a beam search is not
# pinned to one output, so a whole-sentence assertion fails on a decoder update
# that is not a regression. And "some text appeared" would pass on a model
# translating in the wrong direction.
#
# The second half is what earns the minutes: **the reverse pair, on the same
# page.** A direction is a checkpoint, so a control that changed the label
# without changing the model keeps translating en->de — and a German output for
# a German input is the only thing that catches it. The unit suite cannot: it
# mocks the worker away.
fe-e2e-translate:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "translation"

# Run only the @slow summarization specs: a real T5-small load (154 MB on
# WebGPU, 202 MB on WASM) and a real summary of a known article.
#
# Two assertions and one **measurement**. The assertions are that the summary
# keeps the article's subject and is shorter than the input — "some text
# appeared" passes while a seq2seq echoes its input back, which is what a
# min_length fighting a max_new_tokens produces.
#
# The measurement is #46's Phase 0, re-taken. The gate — does distilbart open a
# q8 session on WebGPU — was settled on a box with no GPU at all, only
# SwiftShader, whose 83 s per summary says nothing about real hardware. This
# recipe is where the latency figure comes from, and where a runtime upgrade
# that changes it becomes visible rather than silent. It is logged, not
# asserted: a latency threshold in CI is a flake.
fe-e2e-summarize:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "summarization"

# Run only the @slow text-generation specs: a real SmolLM2-360M load (273 MB at
# q4f16 on WebGPU, 365 MB at q8 on WASM) and real streamed generations.
#
# Two assertions. The first is a known continuation on an unambiguous prompt —
# "some text appeared" passes while the chat template is wrong, or the tokenizer
# is, or the user's own prompt is being handed back, all of which read fluently.
#
# The second is the one that earns the minutes: **greedy, run twice, must be
# byte-identical.** It is the only assertion that proves the decoding parameters
# reach the model at all — a page that dropped them would still generate, still
# look right and still pass the first. It is also the property the page depends
# on, since a repetition loop is only attributable to greedy decoding if greedy
# decoding is reproducible.
#
# No GPU required: the default entry has a measured WASM path, and on an adapter
# without shader-f16 the worker resolves to WASM by itself (pickBackendForF16).
fe-e2e-textgen:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "text generation"

# Run only the @slow text-ranking specs: a real pair load (91 MB on WebGPU,
# 46 MB on WASM — an embedder *and* a cross-encoder, both live at once) and all
# four retrieval stages over the page's own corpus.
#
# **The assertion is that the stages disagree, in a particular direction.** A
# spec where all four rank the same document first proves nothing about three of
# them, and would be satisfied by a page quietly rendering the BM25 list four
# times — which is this page's most plausible bug. So the corpus is built around
# a query whose best answer shares no vocabulary with it, and the spec asserts
# that BM25 does **not** find it while the dense and reranked stages do.
fe-e2e-rank:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "text ranking"

# Run only the @slow embedding specs: a real all-MiniLM-L6-v2 load (43 MB on
# WebGPU / 22 MB on WASM — the cheapest floor in the app) and real cosines.
#
# **The assertion is a spread, not a threshold.** Dropping the pooling and
# normalise options — or pooling a CLS-trained checkpoint by the mean — does not
# fail: it produces embeddings whose cosines all sit in a narrow band near 0.9,
# so every pair looks alike and the page looks like it works. "The paraphrase
# scores above 0.5" passes comfortably on exactly those collapsed vectors; a
# *gap* between the paraphrase and the unrelated pair does not.
#
# It also pins the truncation control, which has two halves that fail silently:
# the ranking must survive the cut, and both vectors must still read
# 1.000 afterwards — a missing renormalisation leaves a working-looking slider
# that scales every similarity by an arbitrary factor.
fe-e2e-embed:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium --workers=1 text-models.spec.ts -g "embedding"

# Run the Tabular specs: the whole model ladder fitted in a real browser on a
# bundled sample, in the `webgpu` project because half of it is real WGSL.
#
# **The assertion is above the majority-class baseline**, never "a number
# appeared". A class prior is the easiest thing in any dataset to learn, so a
# page whose fit is broken still renders a confident accuracy — /graph-classification
# settled this. The spec also pins the two claims the page makes in words: the
# neural network loses to the trees, and the threshold slider re-reads the fit
# rather than refitting it.
#
# Not @slow: nothing is downloaded, so the whole file is seconds.
fe-e2e-tabular:
    cd frontend && npx playwright test --project=webgpu --workers=1 webgpu/tabular.spec.ts

# Run the forecasting spec. Not @slow and not in the webgpu project: the page
# downloads nothing, fits nothing and constructs no Worker — which is the first
# thing the spec asserts, because a later refactor could quietly add one.
#
# **The assertion is that the window spread is wide around the single split.**
# "A chart appeared" would pass while the backtest reused one split's numbers
# for every window, which is this page's most plausible bug and renders as a
# perfectly flat strip. It is part of `just fe-e2e`; this recipe runs it alone.
fe-e2e-forecast:
    cd frontend && npx playwright test --project=chromium --workers=1 forecast.spec.ts

# Run the /rl spec: a real worker trains the default FrozenLake grid and the
# page's arrows are checked against value iteration's exact optimal policy.
# Not @slow — nothing is downloaded and Phase 0 put every step on the CPU, so
# a full run is seconds. It is part of `just fe-e2e`; this runs it alone.
#
# **The assertion is a named arrow and 11-of-11 agreement, never "a curve went
# up"** — a wrong Bellman update still finds the goal on a 4×4 grid.
# Runs /rl's spec alone: a real training run, pinned by a named arrow (seconds)
fe-e2e-rl:
    cd frontend && npx playwright test --project=chromium --workers=1 rl.spec.ts

# Runs /discrete-maths' spec alone: BFS and walk counts against published answers
# (the Petersen graph's diameter, an even cycle's parity), no worker, no request (seconds)
fe-e2e-discrete:
    cd frontend && npx playwright test --project=chromium --workers=1 discrete-maths.spec.ts

# Re-measure RL's Phase 0: steps per second on the CPU against the GPU matmul,
# and the cost of posting render state per step against 60 Hz. Logged, not
# asserted — it is the table `src/rl/limits.ts` records. @slow because it is a
# benchmark, not a test.
# Re-measures RL Phase 0: CPU vs GPU steps/s, and per-step posting's cost
fe-e2e-rl-phase0:
    cd frontend && E2E_SLOW=1 npx playwright test --project=webgpu --workers=1 webgpu/rl-phase0.spec.ts

# Run the @slow /robotics spec: a real OWLv2 + Depth Anything load on the city
# street sample, pinned by **geometry** — the hatchback in the foreground must be
# ranked nearer than the car up the road. That is the only assertion that
# catches an inverted depth convention; every count-based check passes it.
# Needs a GPU with shader-f16: OWLv2's q8 export does not open on WASM.
# Runs /robotics' real grounding spec (needs a shader-f16 GPU)
fe-e2e-robotics:
    cd frontend && E2E_SLOW=1 npx playwright test --project=webgpu --workers=1 webgpu/robotics.spec.ts

# Run /robotics' behaviour-cloning specs: train both demonstration mixes at one
# seed and assert **both** halves — the both-ways policy collides and the
# one-way policy reaches. The failure alone is not evidence. Not @slow: nothing
# downloads, and a run is under a second; it is part of `just fe-e2e`.
# Runs /robotics' cloning specs: the failure beside its control (seconds)
fe-e2e-cloning:
    cd frontend && npx playwright test --project=chromium --workers=1 robotics.spec.ts -g "behaviour cloning"

# Check every model id (audio + vision + multimodal + text) still resolves on
# the Hugging Face Hub, that each vision entry publishes the dtypes both backends
# ask for, that the VLM entries publish their three q4f16 graphs, and that the
# VLM and text catalogues still match the download sizes they quote, and that
# each embedding entry's pooling matches its upstream training config (seconds)
fe-e2e-models:
    cd frontend && E2E_SLOW=1 npx playwright test --project=chromium model-ids.spec.ts

# Run E2E tests in the interactive Playwright UI
fe-e2e-ui:
    cd frontend && npm run test:e2e:ui

# Run E2E tests in a headed browser
fe-e2e-headed:
    cd frontend && npm run test:e2e:headed

# Run only the WebGPU E2E project: real WGSL, each kernel cross-checked against a
# CPU reference. On a machine with no GPU device node Chromium falls back to
# SwiftShader — slow, but numerically real — so these run on a CI runner too.
fe-e2e-webgpu:
    cd frontend && npx playwright test --project=webgpu

# Open the last Playwright HTML report
fe-e2e-report:
    cd frontend && npm run test:e2e:report

# ── Dev ────────────────────────────────────────────────────────────────────────

# Install all dependencies (backend + frontend)
install: be-install fe-install

# Start the db container if not already running
db-up:
    @docker compose ps --status running db | grep -q db \
        && echo "DB already running." \
        || (echo "Starting DB..." && docker compose up -d db && echo "Waiting for DB to be ready..." && sleep 3)

# Start the Redis + Celery worker + beat containers if not already running
celery-up:
    #!/usr/bin/env bash
    _redis_up=$(docker compose ps --status running redis | grep -c redis || true)
    _worker_up=$(docker compose ps --status running celery_worker | grep -c celery_worker || true)
    if [[ "$_redis_up" -gt 0 && "$_worker_up" -gt 0 ]]; then
        echo "Redis + Celery worker already running."
    else
        echo "Starting Redis + Celery worker + beat..."
        docker compose up -d redis celery_worker celery_beat
    fi

# Run the Celery worker locally (outside Docker) — useful for debugging tasks
celery-worker:
    cd backend && uv run celery -A core worker --loglevel=info --concurrency=2

# Run Flower monitoring UI locally (port 5555)
flower:
    cd backend && uv run celery -A core flower --port=5555

# Tail Celery worker logs
celery-logs:
    docker compose logs -f celery_worker

# Run backend and frontend dev servers concurrently (uses overmind if available)
dev: db-up celery-up
    #!/usr/bin/env bash
    echo "Starting backend and frontend dev servers..."
    echo "  Backend : http://localhost:8006"
    echo "  Frontend: http://localhost:5180"
    _pids=()
    _cleanup() {
        echo ""
        for pid in "${_pids[@]}"; do kill "$pid" 2>/dev/null || true; done
        wait 2>/dev/null || true
    }
    trap _cleanup INT TERM EXIT
    if command -v overmind &>/dev/null; then
        overmind start
    else
        just be-dev &
        _pids+=($!)
        just fe-dev &
        _pids+=($!)
        wait "${_pids[@]}"
    fi

# ── Database ───────────────────────────────────────────────────────────────────

# Open a psql session via Docker
db-shell:
    docker compose exec db psql -U appuser -d appdb

# Reset the database (drops volumes and re-applies migrations)
db-reset: down-v up-d be-migrate
    @echo "Database reset complete."

# ── Utilities ──────────────────────────────────────────────────────────────────

# Print the root .env with every value masked (keys only — it holds real secrets)
env:
    @[ -f .env ] && sed -E 's/^([A-Za-z_][A-Za-z0-9_]*)=.+$/\1=****/' .env || echo "(.env not found — run just env-init)"

# Copy .env.example to .env (safe — skips if it already exists)
env-init:
    @if [ -f .env ]; then echo ".env already exists"; else cp .env.example .env && echo "Created .env"; fi

# Clean Python bytecode and cache files
clean:
    find backend -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true
    find backend -name "*.pyc" -delete 2>/dev/null || true

# Clean everything including node_modules and build artefacts
clean-all: clean
    rm -rf frontend/node_modules frontend/dist
