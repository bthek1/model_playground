# Local setup

You need Docker 24 or later with Compose 2.20 or later. To run the halves outside Docker you also need
Python 3.13 with [uv](https://github.com/astral-sh/uv), Node.js 20 with npm, and
[just](https://github.com/casey/just).

## 1. Create the environment file

```bash
git clone <repo-url> && cd model_playground
just env-init        # or: cp .env.example .env
```

There is **one** `.env`, in the project root. Django, Vite and every development service read it. Only
`VITE_*` keys reach the browser. The defaults work without edits for
`just up`. `just env` prints the file with its values masked. Production uses `.env.prod` instead (see [`deployment.md`](deployment.md)).

`backend/tests/test_env_config.py` and `frontend/src/__tests__/envExposure.test.ts` check this layout.

> **Older checkout?** Before #61 there were two files, `backend/.env` and `frontend/.env`. Nothing reads
> them now. Copy their values into the root `.env`, check that the app starts, then delete both by hand.

**To run Django on the host** (`just dev` or `just be-dev`), use the ports that Compose publishes:

```bash
DATABASE_URL=postgres://appuser:apppassword@localhost:5436/appdb
CELERY_BROKER_URL=redis://localhost:6381/0
```

## 2. Start the stack

| You want | Run |
|---|---|
| Everything in Docker | `just up` |
| Database, Redis and Celery in Docker, both dev servers on the host | `just install` once, then `just dev` |
| The backend only | `just db-up && just be-dev` |
| The frontend only | `just fe-dev` |

`just be-dev` also makes and applies migrations. With `just up`, apply them once yourself:

```bash
docker compose exec backend python manage.py migrate
docker compose exec backend python manage.py createsuperuser   # optional
```

## 3. Open it

| Service | URL |
|---|---|
| Frontend | https://localhost:5180 |
| API health check | http://localhost:8006/api/health/ |
| Django admin | http://localhost:8006/admin/ |
| Flower (after `just flower`) | http://localhost:5555 |
| PostgreSQL | `localhost:5436` |
| Redis | `localhost:6381` |

**The dev server uses HTTPS with a self-signed certificate.** `navigator.gpu` exists only in a
[secure context](https://developer.mozilla.org/en-US/docs/Web/Security/Secure_Contexts), so plain HTTP
from another machine hides WebGPU. Open `https://<lan-ip>:5180` and accept the warning once. In Chrome,
choose **Advanced → Proceed**, or type `thisisunsafe` on the warning page.

## 4. Run the tests

```bash
just be-test      # pytest
just fe-test      # Vitest
just fe-build     # type-check and build
just fe-e2e       # Playwright; run `just fe-e2e-install` once first
```

## Troubleshooting

| Problem | Fix |
|---|---|
| `migrate` cannot connect | Postgres is still starting. Wait a few seconds and retry |
| A port is in use | Change the host port in `docker-compose.yml` |
| `uv: command not found` | `curl -LsSf https://astral.sh/uv/install.sh \| sh` |
| The app says WebGPU is unsupported | Check that the page is HTTPS, then see [`webgpu-inference.md`](../explanations/webgpu-inference.md) |
