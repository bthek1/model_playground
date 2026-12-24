# Deployment

How to put Model Playground on the internet. The rules that fail silently are in
[`docs/modules/deployment.md`](../modules/deployment.md).

There are two deployments:

- **The full stack** (§1–§9) is `docker-compose.prod.yml`: **Caddy** (TLS) → **nginx** (the built SPA and
  `/api` forwarding) → **gunicorn** (Django) → **Postgres** + **Redis**, with a Celery worker and beat. It
  needs a VM. It is the only one with sign-in and the registry.
- **The static frontend** (§10) is `frontend/dist` built with `VITE_BACKEND=off`, in S3 behind CloudFront
  at **https://playground.benedictthekkel.com**. Every model page works there. CI deploys it on each push
  to `main`.

---

## 1. The one constraint that shapes everything

**The SPA and the API must be served from the same origin, over HTTPS.**

- **`src/api/client.ts` ships an empty base URL,** so the app calls `/api` on the origin that served the
  page. The Vite dev server forwards that in development, and nginx does in production. A second origin is
  blocked three ways: mixed content, CORS and the browser's Local Network Access gate.
- **`navigator.gpu` only exists in a secure context.** Over plain HTTP on anything but `localhost`,
  `detectWebGPU()` returns `unsupported` on working hardware, and model pages fall back to WASM. TLS is a
  functional requirement.

Caddy gets certificates automatically, and nginx forwards `/api`, `/admin` and `/static` on the same
hostname. **CORS is not involved**, so `CORS_ALLOWED_ORIGINS` defaults to empty in
`core/settings/prod.py`.

> **Splitting the frontend onto a static host while keeping a backend** re-opens the problem. You would
> need `VITE_API_BASE_URL`, HTTPS on an API domain and a CORS allowlist. To add a backend to the static
> site, use a second CloudFront origin (§10.8).

**Model weights are not a deployment problem.** The browser fetches them from the Hugging Face CDN
(`ModelCard.weights_url`). If you add a `Content-Security-Policy`, it must not block `huggingface.co` or
`cdn-lfs*.hf.co`, and response headers must not disturb the `transformers-cache` bucket that
`model/cache.ts` probes. Ship no CSP rather than one that silently breaks every model load.

---

## 2. What you need

- A host with Docker and the Compose plugin. 2 GB RAM is enough, because the server runs no inference.
- A domain whose A/AAAA record already points at that host. **DNS must resolve before the first start**,
  or certificate issuance fails.
- Ports **80** and **443** reachable. Port 80 carries the ACME challenge and the HTTP→HTTPS redirect.

---

## 3. First deploy

```bash
git clone <repo-url> && cd model_playground

cp .env.prod.example .env.prod
just secret-key          # paste into SECRET_KEY
$EDITOR .env.prod        # DOMAIN, ACME_EMAIL, ALLOWED_HOSTS,
                         # CSRF_TRUSTED_ORIGINS, POSTGRES_PASSWORD

just prod-config         # renders the compose file; fails loudly on a missing var
just up-prod             # build and start
```

`.env.prod` sits beside `docker-compose.prod.yml` and is gitignored.
[`.env.prod.example`](../../.env.prod.example) is the source of truth for the required variables. Each is
`${VAR:?}` in the compose file, so a missing value stops the stack.

**Always pass `--env-file .env.prod`.** The `just *-prod` and `prod-*` recipes do. Compose reads the root
`.env` by default, and that is the *development* file (#61). `backend/tests/test_env_config.py` fails on a
production compose command in the justfile or these docs that drops the flag.

Three that are easy to get wrong:

| Variable | Shape | Why |
|---|---|---|
| `ALLOWED_HOSTS` | `playground.example.com` | Hostnames, comma-separated, **no scheme** |
| `CSRF_TRUSTED_ORIGINS` | `https://playground.example.com` | **With** the scheme. Django checks the `Origin` header against it, so `/admin/` logins fail without it |
| `SECRET_KEY` | 50 random characters | Changing it invalidates every session and password-reset link |

Then create the first user:

```bash
docker compose --env-file .env.prod -f docker-compose.prod.yml exec backend python manage.py createsuperuser
```

### Verifying it worked

```bash
curl -I https://your-domain/                      # 200, and a valid certificate
curl -s https://your-domain/api/registry/models/  # JSON: nginx reached Django
```

Then in a browser:

1. Open `https://your-domain/admin/`. It must render **styled**, or WhiteNoise is not serving `/static/`.
2. Open a model page (say `/image-classification`) and load a model to `ready`. Only this check proves
   that TLS, WebGPU, the Hugging Face CDN and the cache bucket all work.

---

## 4. Routine deploys

```bash
just deploy     # git pull --ff-only, rebuild, restart
```

**Keep the server on `main`.** `just deploy` ships whatever branch is checked out, so another branch
quietly ships unfinished work. See [`onboarding.md`](onboarding.md).

Migrations run automatically, in one place. The `migrate` service sets `RUN_MIGRATIONS=1`, applies them
and exits. `backend`, `celery_worker` and `celery_beat` run with it `0` and wait on
`service_completed_successfully`. So replicas never race, and nothing serves before its tables exist.

```bash
just logs-prod          # tail everything
just down-prod          # stop (volumes kept)
just prod-shell         # Django shell in the running container
```

---

## 5. Backups

The database is the only state worth keeping.

```bash
just prod-backup        # -> backups/YYYYmmdd-HHMMSS.sql.gz
```

Restore:

```bash
gunzip -c backups/<file>.sql.gz \
  | docker compose --env-file .env.prod -f docker-compose.prod.yml exec -T db \
      sh -c 'psql -U "$POSTGRES_USER" "$POSTGRES_DB"'
```

Copy the dumps off the host. A backup on the same disk as the database is not a backup.

---

## 6. How the pieces fit

![Caddy terminates TLS and is the only published service. nginx serves the app and forwards the API to gunicorn, which uses Postgres and Redis.](../diagrams/production-stack.svg)

Only Caddy publishes a port. The rest are reachable only on the compose network.

### The `X-Forwarded-Proto` chain

Caddy terminates TLS and sets `X-Forwarded-Proto: https`. nginx passes it through, and
`SECURE_PROXY_SSL_HEADER` in `prod.py` reads it. A broken link causes one of two failures:

- `/admin/` rejects every POST with a CSRF origin mismatch.
- With `SECURE_SSL_REDIRECT` on, Django sees `http://` and redirects forever. The production compose file
  sets `SECURE_SSL_REDIRECT=False`, because **Caddy already redirects at the edge**.

Never expose the backend container directly to the internet. The header is trustworthy only because the
proxy overwrites it.

### Caching

- `/assets/` is `immutable` for a year, because Vite fingerprints the names.
- `index.html` is `no-cache`. A cached copy would point at chunk names that no longer exist.
- `.wasm` is `application/wasm`. ONNX Runtime's streaming compilation refuses any other type.

### Static files

**WhiteNoise inside the backend container** serves the admin and DRF assets, with hashed names from
`CompressedManifestStaticFilesStorage`. `collectstatic` runs at *build* time, so every replica is identical.
A volume shared with nginx would couple the two containers for a few hundred kilobytes.

---

## 7. Sizing and cost

The server stores catalogue rows and run metadata. Compute and weights are the visitor's browser and the
Hugging Face CDN, so a small VPS serves many users. The Celery worker runs the registry's background tasks,
not models.

---

## 8. Troubleshooting

| Symptom | Cause |
|---|---|
| Every model page says WebGPU unsupported | Not served over HTTPS, or a browser behind a flag (Firefox needs `dom.webgpu.enabled`). See [webgpu-inference.md](../explanations/webgpu-inference.md) |
| `/admin/` renders unstyled | WhiteNoise isn't serving `/static/`. Check that the nginx `location` block reached the backend |
| CSRF verification failed on admin login | `CSRF_TRUSTED_ORIGINS` missing the scheme, or the `X-Forwarded-Proto` chain broken |
| Redirect loop | `SECURE_SSL_REDIRECT` on while Caddy also redirects |
| Deep link 404s, root works | SPA history fallback missing: nginx `try_files` |
| Certificate never issued | DNS doesn't resolve to the host yet, or port 80 is blocked |
| Compose refuses to start, names a variable | A `${VAR:?}` with no value in `.env.prod`, or `--env-file .env.prod` left off |
| Model downloads fail, app loads | A CSP or header change broke the CDN fetch or the cache bucket |

---

## 9. What CI does and does not cover

[`.github/workflows/ci.yml`](../../.github/workflows/ci.yml) runs lint, the Django tests, `check --deploy`,
the frontend unit tests, the production build, the bundle budget, the mocked Playwright suite against that
build (`e2e-static`), the infra tests and a build of both production images.

It does **not** run these. Run them by hand:

- **The mocked suite against the dev server** (`just fe-e2e`), before a release that touches the `@api`
  specs (sign-in, the registry UI) or the `@devserver` specs. The CI job took ~10 minutes and mostly
  repeated `e2e-static`.
- **The `@slow` specs** (`just fe-e2e-slow`), before shipping a model change. They are the only tests with a
  real ONNX Runtime session. See [e2e-testing.md](./e2e-testing.md).

The **full stack** never deploys automatically. The **static frontend** deploys on a push to `main` (§10.4).

---

## 10. Static frontend on S3 + CloudFront

**https://playground.benedictthekkel.com**: the app with no backend (#57).

### 10.1 What it is, and why a backend is not needed

Only three things call `/api`: sign-in (and `useMe`, which the navbar and `/` use), the registry catalogue
on `/home` and `/playground`, and the Celery `TaskTrigger`, which no route renders. `VITE_BACKEND=off`,
read only in `src/lib/features.ts`, removes all three. `/`, `/login` and `/signup` redirect to `/home`.

The pieces are in `infra/` (Pulumi, TypeScript) and `scripts/`:

| Piece | Where | Applied by |
|-------|-------|------------|
| State bucket | AWS CLI, below | an admin, once |
| CI identity: deploy + preview roles | `infra/bootstrap` | an admin, once (`just infra-bootstrap`) |
| Bucket, CloudFront, certificate | `infra/site` | CI on `main`; first time locally (`just infra-up`) |
| DNS: the `playground` CNAME and the ACM validation CNAME | Cloudflare, by hand (§10.3) | an admin, once |
| The files | `scripts/deploy-frontend.sh` | CI on `main`, after `pulumi up` |
| Smoke test | `scripts/smoke-frontend.sh` | CI on `main`, after the upload |
| IndexNow and sitemap dates | `scripts/indexnow-submit.sh` | CI on `main`, last (§10.8c) |

The hostname is `playground`, not `model_playground`, because certificates may not contain `_`.

### 10.2 Bootstrap (once, locally, with admin credentials)

CI cannot create the identity it authenticates with, so a person does this.

**1. The state bucket.** Pulumi keeps state in S3, so there is no long-lived `PULUMI_ACCESS_TOKEN`. The
stack cannot manage the bucket that holds its own state:

```bash
B=model-playground-pulumi-state-762233760445
aws s3api create-bucket --bucket $B --region ap-southeast-2 \
  --create-bucket-configuration LocationConstraint=ap-southeast-2
aws s3api put-bucket-versioning --bucket $B --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket $B --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-encryption --bucket $B --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
```

Both `Pulumi.yaml` files name it under `backend.url`, so no `pulumi login` is needed.

**2. The GitHub OIDC provider.** It is an account-wide singleton that other projects' roles trust, so
`infra/bootstrap` **looks it up and never owns it**. It exists in this account. In an account without one:

```bash
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com --client-id-list sts.amazonaws.com
```

**3. The stacks.** They use a passphrase secrets provider. Neither stack holds a secret value today. If you
add one, move to `awskms://` (about $1/month).

**The two stacks have different passphrases since 2026-12-24.** `bootstrap` was reset after its passphrase was
lost. The GitHub secret opens `site` only, so do not overwrite it with the `bootstrap` one. Pulumi reads
only `PULUMI_CONFIG_PASSPHRASE` from the shell, and `just` does not load `.env`.

```bash
export PULUMI_CONFIG_PASSPHRASE=...        # the same value goes to GitHub below
just infra-install
(cd infra/bootstrap && pulumi stack init production --secrets-provider passphrase)
(cd infra/site      && pulumi stack init production --secrets-provider passphrase)
git add infra/*/Pulumi.production.yaml     # init added an encryptionsalt; commit it
just infra-bootstrap                       # prints deployRoleArn and previewRoleArn
```

**4. GitHub.** In the repository settings, add:

- an **environment** named `production`, with deployment branches limited to `main` (and required reviewers,
  if a release should wait for a click);
- **repository variables** `AWS_DEPLOY_ROLE_ARN` and `AWS_PREVIEW_ROLE_ARN`, from the bootstrap outputs. A
  job's `if:` can only read repository-level ones. `deploy` and `preview` are skipped while they are unset;
- a **repository secret** `PULUMI_CONFIG_PASSPHRASE`, the passphrase of the `site` stack.

### 10.3 The first site deploy (locally)

```bash
just infra-up          # 5–30 minutes the first time: ACM DNS validation + CloudFront propagation
just deploy-frontend   # VITE_BACKEND=off build, upload, smoke test
```

Run the first `pulumi up` by hand. Validation and propagation can outlast a CI job, and a half-created
distribution is easier to watch from a terminal. After that, CI owns it.

**DNS is on Cloudflare, by hand (#73).** The nameservers moved from Route 53 on 2026-12-24. Two records serve
this site, both **DNS only** (grey cloud, not proxied):

| Name | Type | Target |
|------|------|--------|
| `playground` | CNAME | the distribution: `pulumi stack output cloudfrontDomain` |
| `_<hash>.playground` | CNAME | ACM's validation target: `pulumi stack output certValidationRecord` |

ACM renews against the same validation record, so a renewal needs no action. On a first deploy, or if the
certificate is replaced, `pulumi up` waits at `CertificateValidation` until the record exists. The stack
output is not written until the update finishes, so read the record from ACM while it waits:

```bash
aws acm describe-certificate --region us-east-1 --certificate-arn <arn> \
  --query 'Certificate.DomainValidationOptions[0].ResourceRecord'
```

Add it in Cloudflare and the wait ends. Add the `playground` CNAME once the distribution exists.

### 10.4 What CI does

- **On a push to `develop`,** `preview` assumes the **read-only** role and runs
  `pulumi preview --refresh`, so drift is visible before a release.
- **On a push to `main`,** `deploy` waits for `frontend`, `e2e-static` and `infra`. It assumes the **deploy**
  role, runs `pulumi up`, uploads the **same `dist` artifact** that `e2e-static` tested, runs the smoke test,
  then runs IndexNow. `concurrency: deploy-production` makes a second release wait.

The smoke test (`scripts/smoke-frontend.sh`) checks the live site:

- `/home` is 200, with `max-age=0` and an `s-maxage`. It logs `x-cache` on a repeat request.
- `/` and `/ASR/` are 301s to `/home` and `/asr`, and `http://` redirects to `https://`.
- An unknown path is a **404** whose body is still the app shell.
- A real `/assets/*.js` is `immutable`, and a real `.wasm` is `application/wasm`.
- `/asr` is its **own** page: its canonical names it.
- `robots.txt` names the sitemap, and `sitemap.xml` lists `/asr`.
- Every request verifies the certificate, and the bucket's own URL answers 403.

It retries `/home` for up to five minutes (`SMOKE_ATTEMPTS` × `SMOKE_WAIT` seconds, 30 × 10 by default).

### 10.5 The trust model

The repository is public, and the AWS account holds other sites and certificates.

- **Trust is the OIDC `sub` claim, exact-matched.** Never widen either to `repo:bthek1/model_playground:*`.

  | Role | Trusts | Note |
  |---|---|---|
  | deploy | `repo:bthek1/model_playground:environment:production` | A fork's pull request cannot claim an environment |
  | preview | `repo:bthek1/model_playground:ref:refs/heads/develop` | The job must not declare an `environment:`, which changes the subject |

- **Neither role can touch DNS.** `policies.test.ts` fails on any `route53:` action, and `site.test.ts` on any
  Route 53 resource or lookup.
- **Resources that cannot be named in advance are scoped by tag.** Updating or deleting an ACM certificate or
  a distribution requires `project=model-playground`. Certificates can be requested only for this domain, in
  us-east-1.
- **No `*:*`.** The site bucket's `s3:*` is scoped to that bucket. Only reads that AWS cannot scope (`List*`)
  are unscoped.

### 10.6 The upload, and why it is ordered

Files are **not** Pulumi resources. Pulumi would delete the previous build's hashed chunks at once, and break
every open tab that later lazy-loads a route. The script:

1. uploads `assets/**` first, `public, max-age=31536000, immutable`;
2. uploads `*.wasm` with an **explicit** `application/wasm`, because the CLI's MIME guess is not a contract;
3. uploads each `<route>/index.html`, then `404.html` with `--metadata status=404`, `robots.txt` and
   `sitemap.xml`, then `site.webmanifest` and `index.html` **last**. All are
   `public, max-age=0, s-maxage=300, must-revalidate` with an explicit content type;
4. **never deletes.** An asset that the new build does not reference is re-written tagged `stale=true`, once.
   A lifecycle rule expires it 30 days later (`site:staleAssetDays`). Re-writing resets the object's age, so
   tagging it on every deploy would restart its clock. A chunk that comes back is re-uploaded untagged;
5. invalidates only `/index.html` and `/site.webmanifest`. Everything else leaves the edge within 5 minutes,
   and one path per route would spend the free invalidation allowance in a few deploys.

**HTML at the edge (#68).** `max-age=0, must-revalidate` makes a returning tab ask every time, and
`s-maxage=300` lets the edge answer. Plain `no-cache` made CloudFront revalidate every request with the bucket
in `ap-southeast-2` (`x-cache: RefreshHit`): `/home` took 1.11 s from Germany.

**Routing** is a CloudFront Function, `infra/site/spa-rewrite.js`. A path whose last segment has no dot is a
route:

| Path | Response |
|---|---|
| listed in `ROUTES` | its own `/<route>/index.html` |
| listed in `APP_ROUTES` (`/login`, `/signup`) | the root `/index.html` |
| `/`, a trailing slash, an upper-case letter | a **301** to the canonical form, absolute `Location`, query string kept |
| anything else | `/404.html` with a real **404** status |

A route that contains a dot would bypass this. `spa-rewrite.test.ts` checks that none does.

**Headers.** There is **no CSP** (§1). HSTS is a year with `includeSubDomains` and **no `preload`**, because
the preload list takes registrable domains only, and this stack does not own the apex (#67). Source maps are
**not published**: they would double the upload, and the repository is public.

### 10.7 Cost

About **$0** inside the always-free tier: ~1 TB/month of CloudFront transfer, at ~25 MB per cold visitor. The
certificate is free. Only a traffic spike past the free tier costs money, and a CloudWatch billing alarm is
the guard if you want one.

### 10.8 Adding a backend later

1. Add Django as a **second CloudFront origin**, with ordered cache behaviours for `/api/*`, `/admin/*` and
   `/static/*` ahead of the default. Disable caching and allow all methods.
2. Build with `VITE_BACKEND=on`. The site stays single-origin, so the empty `VITE_API_BASE_URL` still works and
   there is no CORS.

Until then, `/api/anything` on this deploy is an unknown path: it gets `404.html` with a 404.

### 10.8a Analytics: `/ingest/*` (#60)

A second origin, PostHog's ingestion host, sits behind an ordered `/ingest/*` behaviour that matches before the
default. Without it `spa-rewrite` answers `/ingest/e/` and every event vanishes. It caches nothing, and
`ingest-strip.js` removes the prefix.

- Set the **project** key (`phc_`, public) as the repository variable `VITE_POSTHOG_KEY`. Unset, the site ships
  with analytics off.
- Run `just posthog-setup` once, locally, with the personal key. See
  [analytics.md §5](../explanations/analytics.md).
- An EU project also needs `pulumi config set site:posthogHost eu.i.posthog.com`.

### 10.8b Legal pages and notices (#62)

- Before a deploy, make sure **`CONTACT_EMAIL`** (`frontend/src/legal/site.ts`) is a working inbox. Every legal
  page publishes it.
- The build writes `dist/THIRD-PARTY-NOTICES.txt`, and `check:bundle` fails if it is missing.
- A new host that the browser fetches from needs a row in `src/legal/recipients.ts`. See
  [legal.md](../explanations/legal.md).

### 10.8c Search engines: per-route pages, sitemap, redirects (#63–#65)

A single-page app serves every URL the same empty shell, and most crawlers never run the JavaScript. So
`frontend/scripts/seoPages.ts` writes, from the pure `frontend/src/seo/`:

- **`dist/<route>/index.html`** for every page in `SITE_PAGES`: home, every task, the notes index and each note,
  `/about` and the four legal pages. Each has its own title, description, canonical, `og:url`, absolute
  `og:image` (`/og/<path>.jpg`), JSON-LD and a static body in `#root`. A task page's body is its breadcrumb,
  `<h1>`, tagline, "About this page" text and sibling links. A note's body is the **whole article**.
- **`dist/sitemap.xml`**, undated, and **`dist/robots.txt`**, which allows all but `/ingest/`.
- **`dist/404.html`**, the shell with `noindex`.

| Page | JSON-LD |
|---|---|
| home | `WebApplication` with its `author` |
| task | `WebPage` with its breadcrumb |
| note | `TechArticle` |
| `/about` | `AboutPage` |
| legal | `BreadcrumbList` |

The rules for copy, titles, `ROUTES` and share cards are in
[`modules/deployment.md`](../modules/deployment.md#checklist-adding-a-page). For a build on another host, set
`SITE_URL` in its environment.

**A 404 without a custom error response.** S3 returns the `status=404` metadata as `x-amz-meta-status`. The
**viewer-response** function `infra/site/object-status.js` makes it the status line and drops the header. The
body is still the app, so visitors see the not-found page.

**Deploy order.** `pulumi up` updates the functions before the upload writes the files. For about a minute, a
route new to `ROUTES` answers 403. That is expected.

**Search Console.** The **Domain** property `benedictthekkel.com` is verified by a TXT record
(`google-site-verification=…`) at the zone apex. It was added by hand on 2026-10-12 and is on Cloudflare. No
stack will recreate it. The sitemap was submitted the same day. A new property shows "Couldn't fetch" with no
*Last read* date until Google first fetches it, which is a queued fetch and not an error. Bing Webmaster Tools
imports the property from Search Console.

**IndexNow (#69).** After the smoke test, `scripts/indexnow-submit.sh` tells Bing, Yandex, Seznam, Naver and
others (**not Google**) which pages changed:

- **The key is public by design.** `frontend/public/<32 hex>.txt` holds its own name, and an engine fetches it
  to confirm who controls the host.
- The build writes `dist/seo-manifest.json`, a digest per page of what a crawler reads. It does not digest the
  built HTML, whose chunk names change on most deploys.
- The script diffs the **live** manifest against the new one and POSTs only new, changed and removed pages to
  `api.indexnow.org`. It uploads the new manifest **only on 200/202**, so the next deploy retries a failure.
- It **never fails the job**. A problem is a `::warning` annotation. If the old manifest cannot be fetched, it
  skips and does not resubmit everything.
- Check what arrived in Bing Webmaster Tools → IndexNow.

**`<lastmod>` comes from the same diff (#72).** The recorded manifest is `{ path: { digest, modified } }`. An
unchanged page keeps its date, and a new or changed page gets today (UTC). The script re-uploads the sitemap
with dates on every run that reaches the diff, whether or not IndexNow succeeds. Otherwise the undated sitemap
stays live. A manifest in the old `{ path: digest }` shape seeds today once, and is recorded even when nothing
is submitted.

### 10.8d Dashboards

All three need the operator's login.

| Dashboard | What it answers |
|---|---|
| [Google Search Console](https://search.google.com/search-console/index?resource_id=sc-domain%3Abenedictthekkel.com) (Domain property `benedictthekkel.com`) | Which pages Google has indexed and why not the rest (**Pages**), the queries and clicks each page gets (**Performance**), and per-URL inspection. The coverage check in #70 reads it. |
| [Bing Webmaster Tools](https://www.bing.com/webmasters/backlinks?siteUrl=https://benedictthekkel.com/) | Backlinks to the site, Bing's index, and what IndexNow submissions arrived (**IndexNow**). |
| [PostHog — product analytics](https://us.posthog.com/project/637451/dashboard/2171207) | Anonymous page views, model loads and runs ([analytics.md](../explanations/analytics.md)). Only the shipped static build sends anything. |

**Reading Search Console's "Why pages aren't indexed".** A *Domain* property reports every host under
`benedictthekkel.com`. First check which host a row names and when it was crawled:

| Reason | What it means here | What to do |
|---|---|---|
| **Redirect error** | A bug only if the live redirect is wrong. A crawl from before a deploy keeps reporting the old behaviour until Google re-crawls. `https://playground.benedictthekkel.com/` was listed (crawled 2026-10-12) for a relative `Location` that 12efccb fixed the same day. | `curl -s -o /dev/null -D - <url>` and check for one `301` with an absolute `Location` to a `200`. If it is correct, click **Validate fix**. |
| …on `https://benedictthekkel.com/` | The apex is **not served by this repo**. It 301s to `https://bthek1.github.io/bthek1_blog/` from a CloudFront distribution managed elsewhere, so the apex itself is never indexed. | Check it the same way. A fix belongs wherever the apex is configured, not in `infra/`. |
| **Discovered – currently not indexed** | Google knows the URL but has not crawled it. Normal for a new domain: 32 of 56 pages a week after the sitemap was submitted. | Nothing in the code. External links and **Request indexing** in URL Inspection speed it up. |
| **Crawled – currently not indexed** | Google fetched the page and chose not to index it. This is a quality judgement, not an error. | Compare the page's own text (`src/seo/copy/<route>.ts`, the note body) with its neighbours. A thin or near-duplicate page is the usual cause. |

### 10.9 How it is tested

A wrong IAM condition, a rebuilt artifact or a cancelled upload looks fine until the day it matters. So each
property has a test that runs without AWS (`just infra-test`, and the `infra` CI job):

| What | Test | Pins |
|------|------|------|
| No `/api` request with the flag off | `frontend/src/__tests__/staticBuild.test.tsx` | the real route tree, MSW's request log, a stale token in storage |
| …at the import | `frontend/src/__tests__/conventions.test.ts` | `VITE_BACKEND` read only in `features.ts`; every `src/api` importer on a named list with its gate |
| …on the built bundle | `frontend/e2e/specs/static-build.spec.ts` (`E2E_STATIC=1`) | the request log again, `/` → `/home`, a deep-link reload |
| IAM documents | `infra/bootstrap/policies.test.ts` | exact `sub`, no `*:*`, no `route53:` action, tag conditions, both stack configs agreeing |
| IAM wiring | `infra/bootstrap/bootstrap.test.ts` (Pulumi mocks) | the OIDC provider looked up, not created; each role gets its own document |
| The site stack | `infra/site/site.test.ts` (Pulumi mocks) | public access blocked, one bucket-policy principal, `redirect-to-https`, no custom error responses, us-east-1 certificate, no Route 53, the validation record exported |
| Deep links and redirects | `infra/site/spa-rewrite.test.ts` | the function's exact bytes and every row of §10.6's routing table; every route in `routeTree.gen.ts` is in one of the two lists |
| Real 404s | `infra/site/object-status.test.ts`, `infra/site/site.test.ts` | the metadata becomes the status and the header is dropped; only a 4xx is honoured; associated as viewer-response |
| SEO output | `frontend/src/seo/*.test.ts`, `frontend/e2e/specs/seo.spec.ts` (`E2E_STATIC=1`) | `ROUTES` equals `SITE_PAGES`, and `APP_ROUTES` equals `APP_ONLY_PATHS`; every page's head, canonical, JSON-LD and `<h1>`; every sitemap URL with no JS; the head after client-side navigation |
| Upload order | `infra/deploy-frontend.test.ts` (stub `aws`) | §10.6's order and content types; no delete; stale-marking once, never a live chunk; the two-path invalidation |
| IndexNow | `infra/indexnow-submit.test.ts` (stub `curl`/`aws`), `frontend/src/seo/indexnow.test.ts` | only changed, new and removed pages; never off-host; the manifest advances only on 200/202; every failure exits 0; one key file; digests ignore `/assets/…` |
| Smoke test | `infra/smoke-frontend.test.ts` (stub `curl`) | passes a healthy site; fails, naming it, on each broken property; reads a sitemap bigger than a pipe buffer |
| Analytics | `infra/site/site.test.ts`, `infra/site/ingest-strip.test.ts`, `infra/workflow.test.ts`, `infra/posthog-setup.test.ts` | the ordered behaviour, its origin and strip function; the `phc_` key on the shipped build only; the setup script never prints the personal key |
| CD wiring | `infra/workflow.test.ts` (reads `ci.yml`) | the `off` artifact built once; `deploy`'s needs, environment, OIDC, no-cancel concurrency and step order; `preview` has no environment and never applies; only those two jobs get a token |

No test shows that a policy is *sufficient*. That surfaces as an `AccessDenied` in `pulumi up`, named by the
statement's `Sid`, and first in `pulumi preview` on `develop`.
