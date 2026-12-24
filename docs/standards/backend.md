# Backend conventions

Rules for `backend/`. Endpoint shapes are in [`api-contracts.md`](api-contracts.md).

**Stack:** Python 3.13, Django 5.1 or later, Django REST Framework, PostgreSQL (psycopg3), simplejwt,
Celery with Redis, django-environ, uv, ruff, mypy, pytest.

## Code

- Prefix every endpoint with `/api/`.
- Use class-based views (`APIView`, `generics.*`, `ViewSet`). The small views in `apps/pages` are the
  exception.
- Put serializers in `serializers.py` and business logic in `services.py`, never in views.
- Return DRF's `Response`, never `JsonResponse`.
- Use `get_object_or_404` and DRF exceptions for HTTP errors, not a raw `try`/`except`.
- `just be-startapp <name>` creates an app under `apps/`. Register it in `INSTALLED_APPS`.

## Models and database

- Use UUID primary keys: `models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)`.
- Call `get_user_model()`. Never import `User`. `AUTH_USER_MODEL` is `accounts.CustomUser`, which signs in
  by email and has no `username`.
- Avoid N+1 queries with `select_related` and `prefetch_related`. Use `bulk_create` and `bulk_update` for
  batches. Index the fields you filter on.
- Use the ORM. Raw SQL is a last resort and must be parameterised.
- Run `just be-makemigrations <app>` after a model change. Never delete a migration.

## Auth

JWT through simplejwt. The default permission is `IsAuthenticated`, so a public view must opt out with
`AllowAny`. See [`auth-flow.md`](../explanations/auth-flow.md).

## Settings and env files

Settings are split into `core/settings/{base,dev,prod,test}.py` and read with django-environ.

- Development reads one root `.env`: Django through `../.env`, Vite through `envDir: ".."`. Only `VITE_*`
  keys reach the bundle, so never widen Vite's `envPrefix`.
- An `env("X")` with no default goes in the root `.env.example`, or in `.env.prod.example` if only
  production needs it. `backend/tests/test_env_config.py` names a missing one.
- Compose reads the root `.env` by default. Every production recipe therefore uses the justfile's
  `prod_compose` variable, which passes `--env-file .env.prod`.
- `frontend/src/__tests__/envExposure.test.ts` fails if a backend key reaches the bundle, or if a
  `VITE_*` key is undocumented.

## Model registry (`apps/registry/`)

`ModelCard` holds metadata, a `weights_url` and a free-form `config`. `InferenceRun` holds metrics the
client reports, saved by `services.record_inference_run()`. Public models are readable by anyone. Writes
need a token, and users see only their own runs. **The backend never runs inference.**

## Async tasks

Define tasks with `@shared_task` in `apps/<app>/tasks.py`. See
[`celery_setup.md`](../guides/celery_setup.md).

## Tests and checks

```bash
just be-test                       # pytest, on SQLite with a fast password hasher
just be-test-cov                   # with coverage
just be-lint                       # ruff check (be-fmt formats)
cd backend && uv run mypy .        # type check
```

Use `factory-boy` and `faker` for data and `freezegun` for time. Shared fixtures go in `conftest.py`.
Markers: `slow`, `integration`, `development`.
