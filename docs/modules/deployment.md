# Deployment, SEO and the static site

The rules that fail silently when broken. The procedure is in [`docs/guides/deployment.md`](../guides/deployment.md).

- **Two compose files.** `docker-compose.yml` is development (bind mounts, dev
  servers, throwaway credentials — never deploy it); `docker-compose.prod.yml` is
  production (built images, secrets from `.env.prod` via `--env-file`, only Caddy publishes a
  port). `frontend/Dockerfile.dev` is the dev server; `frontend/Dockerfile` builds
  and serves with nginx.
- **The deployment is single-origin over HTTPS, and both halves are requirements.**
  `src/api/client.ts` ships an empty base URL so the app calls `/api` on its own
  origin — the Vite proxy does that in dev and **nginx does it in production**;
  without it the design inverts into cross-origin calls that fail on mixed
  content, CORS and Local Network Access. And `navigator.gpu` only exists in a
  secure context, so an HTTP deploy makes every model page report `unsupported` on
  hardware that works.
- **`X-Forwarded-Proto` is a chain** — Caddy → nginx → `SECURE_PROXY_SSL_HEADER`.
  Break it and `/admin/` rejects every POST on CSRF, or `SECURE_SSL_REDIRECT`
  loops. The prod compose sets `SECURE_SSL_REDIRECT=False` because Caddy already
  redirects at the edge.
- **Migrations are opt-in** (`RUN_MIGRATIONS=1`, on the `migrate` service only) —
  replicas racing `migrate` is a real failure mode. **WhiteNoise** serves Django's
  static files from inside the backend container, collected at build time, or
  `/admin/` renders unstyled at `DEBUG=False`.
- **nginx serves `.wasm` as `application/wasm`** (ONNX Runtime's streaming
  compilation refuses anything else) and keeps `index.html` `no-cache` while
  `/assets/` is `immutable`. Model weights never touch the server — any CSP must
  not block the HF CDN.
- **`npm run check:bundle`** budgets the entry chunk (with its static imports) and
  every route chunk, and keeps `echarts` and Transformers.js out of the entry; it runs inside the frontend image build, so a leak fails the image.
- CI (`.github/workflows/ci.yml`) runs lint, tests, the build, the bundle budget,
  the mocked Playwright suite **against the shipped static build** (`e2e-static`)
  and both image builds. It does **not** run the `@slow` specs (`just fe-e2e-slow`)
  or the mocked suite against the dev server (`just fe-e2e`) — dropped for time, so
  the `@api` and `@devserver` specs now run by hand only.
  See [`docs/guides/deployment.md`](../guides/deployment.md).
- **The static frontend is a second deployment** (#57, deployment.md §10):
  `VITE_BACKEND=off`, S3 + CloudFront at `https://playground.benedictthekkel.com`,
  Pulumi in `infra/`, deployed by CI on each push to `main` through **OIDC** (no
  AWS keys anywhere). Rules that fail silently if broken:
  - **Read the flag only via `src/lib/features.ts`**, and gate any new `/api`
    caller on it. On CloudFront a stray `/api` call is rewritten to `index.html`
    and answered **200**, so it does not fail — `staticBuild.test.tsx` and
    `static-build.spec.ts` assert *no request on the wire*. Backend-UI specs are
    tagged `@api` and specs that `load("/src/...")` are tagged `@devserver`,
    both of which the `E2E_STATIC=1` pass (built bundle, `vite preview`,
    port 5181, never a reused server) excludes.
  - **The deployed bytes are the tested bytes**: `frontend` builds the `off`
    artifact, `e2e-static` tests it, `deploy` uploads it and never rebuilds.
  - **Uploads are `scripts/deploy-frontend.sh`, never Pulumi resources**: assets
    first, explicit `application/wasm`, `index.html` last, **never `--delete`**
    (superseded assets are tagged `stale` *once*; a lifecycle rule expires them
    30 days on, so open tabs keep their chunks). Deep links are a CloudFront
    Function, never a custom error response.
  - **HTML is cached at the edge, never in the browser** (#68):
    `max-age=0, s-maxage=300, must-revalidate`. Plain `no-cache` makes
    CloudFront revalidate every HTML hit against the **Sydney** bucket (~1.1 s
    from Europe); a browser `max-age` strands a returning tab on the previous
    deploy. The deploy and smoke tests fail on either half.
  - **Trust is the exact OIDC `sub`** — deploy on the `production` environment,
    read-only preview on `refs/heads/develop` (so `preview` must not declare an
    environment). Neither role has any Route 53 grant: DNS is on **Cloudflare,
    by hand** (#73, deployment.md §10.3), and a replaced certificate waits at
    `CertificateValidation` until its CNAME is added there. ACM/CloudFront deletes need the
    `project=model-playground` tag. The GitHub OIDC provider is account-wide and
    looked up, never owned.
  - **CI never cancels an in-progress run on `main`**: cancelling mid-upload
    half-deploys.
  - **A new `/api` caller fails `conventions.test.ts` by name.** Every module
    outside `src/api/` that imports from it is on `API_CALLERS` with the reason
    the static build never reaches it; gate the new one on `BACKEND_ENABLED`,
    then add it with its reason. None of this can be tested by deploying, so
    the CD half of `ci.yml` is itself under test (`infra/workflow.test.ts`) and
    the two scripts run against stub `aws`/`curl` — see deployment.md §10.9.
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
- **The backend image keeps its venv at `/venv`, outside `/app`**, because the development compose
  file bind-mounts over `/app`. The production proxy config is `frontend/docker/nginx.conf`.
