# Product analytics

Anonymous usage counts for the static site, through PostHog: pages opened, models actually **loaded**,
load and run times on real hardware, WebGPU availability, and where loads fail.

Plan: [issue #60](https://github.com/bthek1/model_playground/issues/60).

---

## 1. The rule: what the app did, never what it was given

Several pages promise "nothing is uploaded", and an analytics call is an upload. So no prompt, sentence,
CSV, column name, file name, image, audio, label, model output or error *message* reaches an event. Three
layers enforce it:

| Layer | Where | What it does |
|---|---|---|
| Closed allowlist | `src/analytics/schema.ts` (`sanitize`) | Drops every key not on `ALLOWED_PROPS`. A string must look like an identifier (`[A-Za-z0-9_./:@-]`, no spaces), so a sentence cannot pass even under an allowed key. Errors become an `errorKind` category. |
| The last gate | `src/analytics/client.ts` (`beforeSend`) | Rebuilds each event from `SDK_PROPS` (a strict list, so a property a future SDK adds is dropped) plus the allowlist again. Replaces `$current_url` with origin + route **pattern**. Drops `$referrer`, `$set`, `$set_once`. |
| Off unless asked | `src/lib/features.ts` | `ANALYTICS_ENABLED` is true only in a build with `VITE_POSTHOG_KEY`, and only CI's shipped build has one. Disabled, the facade imports nothing and sends nothing. |

The file is `schema.ts`, never `events.ts`. EasyPrivacy blocks `/analytics/event`, and then the dev server
stops booting.

The events (`src/analytics/schema.ts`):

| Event | Sent from | Properties |
|---|---|---|
| `$pageview` | `usePageviews` in `__root.tsx` | `route`: the matched route **id**, never `location.href` |
| `model_load_started` / `_ready` / `_failed` / `_cancelled` | `useModelWorker` (once, for every task page) | `modelId` (public catalogue id), `task`, `backend`, `loadedInMs` / `elapsedMs`, `retry`, `errorKind` |
| `model_run_completed` / `_failed` | `useModelWorker` | `modelId`, `task`, `runMs`, `errorKind` |
| `webgpu_status` | the facade, once per session | `webgpuStatus` (`unsupported` / `no-adapter` / `adapter`), `shaderF16`. Adapter-level on purpose: saying `ready` would cost a GPU device per visit |
| `feature_used` | the bespoke pages' triggers | a fixed `feature` enum (`rl_train`, `graph_train`, `link_predict`, `graph_classify`, `tabular_classification`/`_regression`, `bfs_step`) and a `family` (algorithm or architecture). Never a row count, column, target or metric from the user's data |

`/time-series-forecasting` sends only its pageview, because it has no trigger.

`/privacy` (#62) describes all this publicly, and its analytics parts render only in a build with a key. If
you change an event or a property, check the wording in `src/legal/recipients.ts`. See
[legal.md](legal.md).

## 2. Phase 0's decisions

- **The SDK build is `posthog-js/dist/module.slim.no-external`**: 49 KB gzip as a lazy chunk, against 98 KB
  for the default build. It has **no external-script loader**, so it cannot fetch session-recording, survey
  or toolbar code whatever the project settings. So no `/ingest/static/*` origin is needed.
- **`persistence: "memory"`**: no cookie, no `localStorage`, no consent banner, and tabular's
  `Storage.setItem` spies stay meaningful. A returning visitor counts as a new one, which is accepted.
- **`person_profiles: "never"`, `advanced_disable_flags: true`**: no person records, and no `/flags` call
  through which the PostHog UI could switch a capture feature on.
- **The opt-out has its own key** (`mp.analytics.optOut`), because memory persistence forgets an SDK-level
  opt-out on reload. Opted out, the SDK chunk is never requested. The switch is in the system panel.
- **The sentence** *"Anonymous counts of which pages and models are used — never your inputs or results."*
  sits beside the switch and beside the privacy claims on `/home` and both tabular pages. A build without a
  key renders neither, because the sentence would be false there. `/home` says "Nothing you give a model is
  sent to a server", which is true in both builds.

## 3. The SDK stays lazy

`src/analytics/client.ts` is the **only** module that imports `posthog-js`. Only `src/analytics/index.ts`
reaches it, by dynamic `import()`, on idle, after the first call. One static import would put the SDK in the
entry chunk (the `INEFFECTIVE_DYNAMIC_IMPORT` trap in [`frontend.md`](../standards/frontend.md)). Earlier
calls are queued (at most 100) and flushed in order. If the chunk is ad-blocked or offline, the facade drops
the queue and stops, so analytics never breaks a page.

`conventions.test.ts` fails, naming the file, if `VITE_POSTHOG_*` is read outside `features.ts`,
`posthog-js` is imported outside `client.ts`, the client is imported statically, or a module calls
`posthog.capture` directly. `check:bundle` fails if `posthog-js` reaches the entry chunk.

## 4. Same-origin ingestion

Events go to `/ingest/*` on the site's own origin. A CloudFront ordered behaviour (`infra/site/index.ts`)
matches **before** the default one. Otherwise `spa-rewrite` would answer `/ingest/e/` with `index.html` and
a 200, and every event would vanish without an error. The behaviour:

- targets `us.i.posthog.com` (`site:posthogHost` overrides it for an EU project);
- uses the managed `CachingDisabled` cache policy and `AllViewerExceptHostHeader` origin request policy;
- carries **its own** viewer-request function, `ingest-strip.js`, which removes the `/ingest` prefix. Never
  use `spa-rewrite.js` there. `site.test.ts` pins which function sits on which behaviour.

Why proxy: ad-blockers leave a first-party path alone, the site keeps deployment.md §1's single-origin
shape, and the E2E assertion "no request leaves the origin" stays true. The deploy role already covers it,
so an ordinary `pulumi up` lands it.

## 5. Setup (once), and the two keys

The dashboard: [PostHog project 637451](https://us.posthog.com/project/637451/dashboard/2171207) (see also deployment.md §10.8d).

| Key | Prefix | What it can do | Where it lives |
|---|---|---|---|
| Personal API key | `phx_` | Read and delete every project in the organisation | `POSTHOG_ALL_ACCESS` in your root `.env`, used **only** by `just posthog-setup` |
| Project API key | `phc_` | Write events to one project. Public by design. | GitHub repository **variable** `VITE_POSTHOG_KEY` |

1. Run `just posthog-setup` (`scripts/posthog-setup.mjs`). It reports the key's region, finds or creates the
   `model-playground` project and prints the `phc_` key. Server-side it turns IP anonymisation on, and
   session recording, heatmaps, surveys, autocapture, exception, console and performance capture off. It is
   idempotent. It never prints the personal key or a response body.

   If PostHog refuses to **create** the project (HTTP 403), the organisation is usually on a one-project
   plan (the free plan is), or the key lacks a write scope. The script then lists the existing projects.
   Adopt one with `just posthog-setup --project <id|name>` (or `POSTHOG_PROJECT`). That changes the
   project's privacy settings to the ones above, which affects anything else that sends to it.
2. Set `VITE_POSTHOG_KEY` as a repository **variable**, not a secret: it ships in the bundle. For an EU
   project, also run `pulumi config set site:posthogHost eu.i.posthog.com`.
3. The next `main` deploy builds with it. `pulumi up` adds `/ingest/*`.

If the personal key must live anywhere but your machine, rotate it and scope a new one to `user:read`,
`organization:read`, `project:read` and `project:write`. Never give it a `VITE_` name. `check:bundle` fails
if any `phx_…` token reaches `dist/`, and `infra/workflow.test.ts` fails if CI mentions it.

## 6. How it is tested

| What | Test |
|---|---|
| Allowlist, identifier rule, error categories | `src/analytics/schema.test.ts` |
| Every init option; `beforeSend` strips URLs, referrers, `$set*`, unknown SDK props | `src/analytics/client.test.ts` |
| Disabled imports nothing and touches no storage or network; queue and flush order; route stamped; opt-out never imports; opt-out survives a reload | `src/analytics/index.test.ts` |
| Load and run funnel from `useModelWorker`; failure sends a category, never the message | `src/model/useModelWorker.analytics.test.ts` |
| Note and switch render only with analytics; the copy; the opt-out key | `src/components/analytics/analytics.test.tsx` |
| Import rules | `src/__tests__/conventions.test.ts` |
| SDK out of the entry chunk; no `phx_` anywhere in `dist/` | `npm run check:bundle` |
| `/ingest/*` order, origin, policies, function; the strip function's bytes | `infra/site/site.test.ts`, `infra/site/ingest-strip.test.ts` |
| CI uses a variable, never a secret, on the shipped build only | `infra/workflow.test.ts` |
| Setup script: find-or-create, idempotent, region, never prints the key | `infra/posthog-setup.test.ts` |
| **The privacy assertion**: a typed sentence and a fitted CSV appear in no decoded payload; pageviews by pattern; query/hash never sent; every request same-origin; the opt-out survives a reload | `e2e/specs/analytics.spec.ts` (`just fe-e2e-static`) |

The E2E traps (PostHog drops headless browsers as bots, and the SDK gzips without saying so) both make a
privacy assertion pass on an empty payload. They are in
[e2e-testing.md](../guides/e2e-testing.md#running-against-the-shipped-static-build), with the `/ingest`
fixture that keeps every test away from PostHog. The bot filter also means that headless crawlers on the live
site produce no events.

Not tested automatically. Check by hand after the first deploy: events appear with anonymised IPs and no
recordings; a browser with Do Not Track sends nothing (`respect_dnt`); an ad-blocker lets `/ingest` through.
