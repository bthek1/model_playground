# Deployment, SEO and the static site

The rules that fail silently when broken. Procedures, settings and dashboards are in
[`docs/guides/deployment.md`](../guides/deployment.md), cited below as "guide §n".

## Checklist: adding a page

1. A `description` in the taxonomy entry.
2. A copy file `src/seo/copy/<route>.ts` and a title in `src/seo/titles.ts`.
3. A line in `ROUTES` in `infra/site/spa-rewrite.js`. A route with a parameter needs one line **per
   value** (`/notes/<slug>`).
4. A share card: `npm run og` (`just fe-og`). Run it again when a heading or description changes.

A route that search engines should not index needs an `APP_ROUTES` line in `spa-rewrite.js` and an
`APP_ONLY_PATHS` entry instead. A route in neither list **404s** at the edge.

## Full stack

- **Never deploy `docker-compose.yml`.** It is development: bind mounts, dev servers, throwaway
  credentials. `docker-compose.prod.yml` is production, always with `--env-file .env.prod`, and only
  Caddy publishes a port. `frontend/Dockerfile.dev` is the dev server, and `frontend/Dockerfile` builds
  and serves with nginx (`frontend/docker/nginx.conf`).
- **Serve the SPA and the API from one origin, over HTTPS.** `src/api/client.ts` has an empty base URL,
  so nginx must forward `/api`. A second origin fails on mixed content, CORS and Local Network Access.
  Over plain HTTP `navigator.gpu` does not exist, so every model page reports `unsupported` on hardware
  that works.
- **`X-Forwarded-Proto` is a chain:** Caddy → nginx → `SECURE_PROXY_SSL_HEADER`. Break it and `/admin/`
  rejects every POST on CSRF, or `SECURE_SSL_REDIRECT` loops. The production compose file sets
  `SECURE_SSL_REDIRECT=False` because Caddy already redirects.
- **Only the `migrate` service sets `RUN_MIGRATIONS=1`.** Replicas would race each other.
- **WhiteNoise serves Django's static files,** collected at build time. Without it `/admin/` renders
  unstyled at `DEBUG=False`.
- **The backend image keeps its venv at `/venv`, outside `/app`,** because the development compose file
  bind-mounts over `/app`.
- **Serve `.wasm` as `application/wasm`.** ONNX Runtime's streaming compilation refuses anything else.
- **Keep `index.html` `no-cache` and `/assets/` `immutable` in nginx.**
- **A CSP must not block the Hugging Face CDN.** Model weights never touch the server.

## CI and the bundle

- **`npm run check:bundle` budgets the entry chunk (with its static imports) and every route chunk.** It
  keeps `echarts` and Transformers.js out of the entry. It runs inside the frontend image build, so a
  leak fails the image.
- **CI does not run the `@slow` specs or the mocked suite against the dev server.** So `@api` and
  `@devserver` specs run only by hand (`just fe-e2e`). Guide §9.
- **CI never cancels an in-progress run on `main`.** Cancelling mid-upload half-deploys.
- **The deployed bytes are the tested bytes.** `frontend` builds the `off` artifact, `e2e-static` tests
  it, and `deploy` uploads it. Never rebuild in `deploy`.

## The static site (#57)

`VITE_BACKEND=off`, on S3 and CloudFront, with Pulumi in `infra/`. CI deploys it on each push to `main`
through OIDC, with no AWS keys anywhere.

- **Read the flag only through `src/lib/features.ts`, and gate every new `/api` caller on it.** At the
  edge a stray `/api` call gets the app's HTML and not JSON. So `staticBuild.test.tsx` and
  `static-build.spec.ts` assert *no request on the wire*, not "no sign-in button".
- **A new `/api` caller fails `conventions.test.ts` by name.** Gate it on `BACKEND_ENABLED`, then add it
  to `API_CALLERS` with the reason that the static build never reaches it.
- **Tag backend-UI specs `@api`, and specs that `load("/src/...")` `@devserver`.** The `E2E_STATIC=1`
  pass (built bundle, `vite preview`, port 5181, never a reused server) excludes both.
- **Upload with `scripts/deploy-frontend.sh`, never as Pulumi resources.** Assets go first and
  `index.html` last. **Never `--delete`:** an open tab still needs its old chunks. Stale assets are
  tagged `stale` *once* and expire 30 days on. Guide §10.6.
- **Deep links are a CloudFront Function, never a custom error response.** That would also turn a future
  `/api` origin's 404s into the app shell.
- **HTML is cached at the edge and never in the browser (#68):**
  `max-age=0, s-maxage=300, must-revalidate`. Plain `no-cache` makes CloudFront revalidate every hit
  against Sydney (~1.1 s from Europe). A browser `max-age` strands a returning tab on the old deploy.
- **Trust is the exact OIDC `sub`.** `deploy` uses the `production` environment. `preview` is trusted on
  `refs/heads/develop`, so it must not declare an `environment:`. Never widen either. Guide §10.5.
- **No stack touches DNS.** It is on **Cloudflare, by hand** (#73). A replaced certificate waits at
  `CertificateValidation` until its CNAME is added there. Guide §10.3.
- **ACM and CloudFront updates and deletes need the `project=model-playground` tag.**
- **The GitHub OIDC provider is account-wide.** Look it up. Never own it in a stack.

## Scripts

- **Never pipe a body into `grep -q`, or into `grep -m1` without `|| true`.** Under
  `set -euo pipefail`, `grep -q` exits at the match, the writer takes SIGPIPE, and a body that *matched*
  fails the check. This failed CI once. `grep -m1` turns a missing header into a silent exit. Capture the
  body, then match with `[[ == ]]`. `infra/smoke-frontend.test.ts` pins both.
- **IndexNow runs last in the deploy job and never fails it (#69).** Every problem is a warning with
  exit 0.
- **`deploy-frontend.sh` must never upload `seo-manifest.json`.** `scripts/indexnow-submit.sh` diffs the
  live copy against the new one, so an early upload would make every diff empty.
- **The build never dates the sitemap.** A build date on every page is a lastmod that Google learns to
  ignore. The IndexNow script adds `<lastmod>` from its diff (#72). It matches `renderSitemap`'s
  one-line `<url><loc>…</loc></url>` shape, pinned by a test.

## Per-page HTML and the edge (#63–#65)

- **Every indexable page has its own HTML file.** `src/seo/` builds `SITE_PAGES` from the taxonomy.
  `scripts/seoPages.ts` writes `dist/<route>/index.html`, `sitemap.xml` and `robots.txt`.
- **Keep `src/seo/` pure, with relative imports.** `vite.config.ts` runs it in Node.
- **`ROUTES` in `spa-rewrite.js` is a copy of the route list,** because the edge has no module system.
  `src/seo/edgeRoutes.test.ts` fails by name when they differ.
- **A redirect needs an absolute `Location`.** Search Console reports a relative one as a "Redirect
  error". `/` goes to `/home`, and trailing slashes and upper case go to the canonical form, all as 301s.
- **A real 404 comes from the object.** `404.html` is uploaded with `status=404` metadata, and
  `object-status.js` turns that into the status. It is keyed on the object, not the URI.
- **`useDocumentHead` keeps the head in step on client navigation,** and drops a served `noindex` on an
  indexable page.
- **`vite preview` mirrors the edge** (route to file, 404s), so the static E2E pass tests what ships.
- **Do not delete the Search Console TXT record at the zone apex.** It is hand-made on Cloudflare, and
  deleting it un-verifies the property.
- **Before you fix a "Redirect error", `curl` the live URL and compare the crawl date with the deploy.**
  The property also covers the apex `benedictthekkel.com`, which this repo does not serve. Guide §10.8d.

## Page copy (#71)

- **Every task page carries its own words, in the app *and* in the static HTML.** Google indexes the page
  after rendering, when `createRoot` has replaced the static `#root`. Other crawlers run no JavaScript.
  Text in only one half is invisible to one of them.
- `src/seo/copy/<route>.ts` holds a `tagline`, 2–4 `about` paragraphs and `aliases`. The route passes
  `copy={copy}` to `ModelPage`. A hand-built header renders `copy.tagline` and
  `<AboutPage copy={copy} />`.
- **Titles use search vocabulary, ≤ 51 characters plus the suffix:** "Speech to Text with Whisper", not
  "Automatic Speech Recognition".
- **Sibling links in the static body are titles only.** With descriptions, Google quoted the Depth
  Estimation sentence as Mask Generation's snippet.
- **`PAGE_COPY` (`seo/copy/index.ts`) is build-only.** The entry imports `render.ts`, so `render.ts` takes
  copy as an argument. `conventions.test.ts` names a route that skips its copy, or an app module that
  imports the whole map.
- `seo/copy/copy.test.ts` checks lengths, uniqueness across pages, and that every alias is used.

## Author, notes and share cards (#72)

- **`legal/site.ts` is the one source for the author** (`OPERATOR`, `AUTHOR_URL`, `SOURCE_URL`). Home's
  `WebApplication` JSON-LD and `/about`'s `AboutPage` name the same `Person`.
- **Notes (`src/notes/`) lead with the exact error string a developer searches for.** Metadata is in
  `notes/meta.ts`, which is in the entry chunk, so keep it small. Bodies are plain-data blocks in
  `notes/bodies/<slug>.ts`, with inline `` `code` `` and `[label](/path)` only (`notes/inline.ts`).
- **`notes/bodies/index.ts` is build-only.** The app loads one chunk per note through `import.meta.glob`,
  and a static import of the index would undo that.
- **Each note's HTML preloads its body chunk *before* the route chunk.** Otherwise the app mounts an empty
  article over the static one.
- **`RelatedNotes` reads the path through `useRouter({ warn: false })`,** so route tests without a router
  render nothing.
- `notes.test.ts` requires a title of ≤ 51 characters, a description of 70–150, 350+ words and links that
  resolve.
- **Share cards are committed, not built.** `npm run og` renders `public/og/<path>.jpg` and
  `og-image.png` with the E2E Chromium. `render.test.ts` names the page on a missing or stale card.
- **`SITE_DESCRIPTION` is pinned equal** in all three `index.html` description tags and the manifest.

## First paint: LCP, CLS and contrast (#67)

LCP (largest contentful paint) is the largest text block painted. CLS is cumulative layout shift.

- **The app must not paint a larger text block than the static HTML did.** `createRoot` replaces the static
  summary 1.8 s later on a throttled phone, and a larger block makes LCP wait for the JavaScript.
- **`/home`'s intro is shared copy** (`HOME_LEAD` and `HOME_PRIVACY` in `src/seo/pages.ts`): one
  `text-base` paragraph in the static page, two smaller `text-sm` ones in the route. Lighthouse mobile
  went 79 → 99–100.
- Task pages still have a JavaScript-bound LCP. Route splitting (#66) took it from 4.05 s to ~2.1 s.
- **`'Geist Fallback'` in `index.css` has a *measured* `size-adjust` and a separate bold face.** A
  `local()` face is never synthesised bold.
- **A loading state has the shape of its answer.**
- **Put anything tall that appears after load behind a closed `<details>`.** The GPU card's limits table
  pushed `/home` down ~300 px on every machine *with* a GPU, which a headless audit does not have.
- `e2e/specs/web-vitals.spec.ts` asserts **geometry**, because headless Chromium does not report paint
  timing reliably.
- **`themeContrast.test.ts` computes contrast from the shipped tokens.** It refuses bare
  `text-amber-600`, `text-emerald-600` and `text-primary-foreground/<80`, which measured under 4.5:1.
