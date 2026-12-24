# Async tasks with Celery

Redis is the broker. Results go to Postgres through `django-celery-results`, and periodic schedules
live in Django admin through `django-celery-beat`.

## Run it

```bash
just celery-up       # redis, worker and beat in Docker
just celery-worker   # a worker on the host, for debugging
just celery-logs     # tail the Docker worker
just flower          # monitoring UI on http://localhost:5555
```

Redis is published on host port `6381`, and the development settings use it by default. Inside Docker,
Compose sets `CELERY_BROKER_URL` to `redis://redis:6379/0`.

**Do not set `CELERY_RESULT_BACKEND` in the environment.** Celery reads that variable before the Django
setting. A worker then writes results to one store while the API reads another, and every task stays
`PENDING`.

## Where things are

| File | Holds |
|---|---|
| `backend/core/celery.py` | The Celery app. It discovers `tasks.py` in every installed app |
| `backend/core/__init__.py` | Imports the app, so `@shared_task` works when Django starts |
| `backend/core/settings/base.py` | The `CELERY_*` settings |
| `backend/apps/pages/tasks.py` | Example tasks: `add` and `process_data` |
| `backend/apps/pages/views.py` | The trigger, status and revoke endpoints |
| `frontend/src/api/tasks.ts`, `hooks/useTaskPoller.ts` | The client and the polling hook |

## How a task runs

1. A signed-in client posts to `/api/tasks/trigger/`. Django queues the task in Redis and returns `202` with a
   `task_id`.
2. A worker takes the task and writes its result to Postgres.
3. The client polls `/api/tasks/<task_id>/` until the status is `SUCCESS`, `FAILURE` or `REVOKED`.

The request and response shapes are in
[`api-contracts.md`](../standards/api-contracts.md#async-tasks).

## Write a task

```python
# backend/apps/<app>/tasks.py
from celery import shared_task

@shared_task(bind=True, max_retries=3, default_retry_delay=10)
def process_data(self, payload: dict) -> dict:
    try:
        return do_work(payload)
    except TransientError as exc:
        raise self.retry(exc=exc) from exc
```

Use `@shared_task`, so the module does not import the app. `bind=True` gives access to `self.retry()` and
`self.request.id`. A task can run twice (see `ACKS_LATE` below), so make it safe to repeat.

## Settings that matter

| Setting | Why |
|---|---|
| `CELERY_RESULT_BACKEND = "django-db"` | Results can be queried through the ORM |
| `CELERY_RESULT_EXTENDED = True` | Stores the arguments, worker and runtime for debugging |
| `CELERY_TASK_TRACK_STARTED = True` | Separates "running" from "queued" |
| `CELERY_TASK_ACKS_LATE = True` | A task returns to the queue if its worker crashes |
| `CELERY_WORKER_PREFETCH_MULTIPLIER = 1` | A long task does not hold back short ones |
| `CELERY_TASK_SOFT_TIME_LIMIT = 300` | Raises `SoftTimeLimitExceeded` at 5 minutes |
| `CELERY_TASK_TIME_LIMIT = 360` | Kills the task at 6 minutes |

Admin pages: `/admin/django_celery_results/taskresult/` for history and
`/admin/django_celery_beat/periodictask/` for schedules.

## Test a task

`core.settings.test` sets `CELERY_TASK_ALWAYS_EAGER` and `CELERY_TASK_EAGER_PROPAGATES`, so `.delay()`
runs inline and raises. No broker is needed.

| You test | Do this |
|---|---|
| Task logic | Call `.delay()` and assert the result |
| A view that dispatches a task | Patch `.delay` and assert its arguments |
| A status endpoint | Patch `AsyncResult` in the view module |
| A periodic schedule | Assert the `PeriodicTask` row, not the timing |
