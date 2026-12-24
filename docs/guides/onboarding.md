# Developer onboarding

## First steps

1. Start the stack with [`local-setup.md`](local-setup.md).
2. Read [`architecture.md`](../explanations/architecture.md) for the layout and the two runtimes.
3. Read the conventions for your half: [`backend.md`](../standards/backend.md) or
   [`frontend.md`](../standards/frontend.md).
4. Before you change a module, read its page in [`docs/modules/`](../modules/).

## Common changes

**A backend endpoint**

1. Find the app under `backend/apps/`, or create one with `just be-startapp <name>`.
2. Change the model, then run `just be-makemigrations <app>`.
3. Add the serializer, the logic in `services.py`, the view, and the URL.
4. Document it in [`api-contracts.md`](../standards/api-contracts.md) in the same commit.

**A frontend route**

1. Add a file in `src/routes/`. The route tree is generated.
2. Add API functions, query keys and types if it calls the backend.
3. For a page that runs a model, follow [`adding-a-task-page.md`](adding-a-task-page.md) instead.

**A model:** follow [`adding-a-model.md`](adding-a-model.md).

## Branches and commits

- Work lands on `develop`. `main` is what has shipped. There is no branch per issue, because the issues
  are phased plans that touch the same files and their branches would conflict with each other.
- An issue is finished when every phase is ticked, the tests pass and the commits are on `develop`. Close
  it then. Merging is a separate release step: `git switch main && git merge --no-ff develop`, then push.
- Create a `feat/`, `fix/` or `chore/` branch from `develop` only for a throwaway spike or work that needs
  its own review.
- Write commit messages in the imperative: "Add user registration endpoint".
- Docs change in the same commit as the code.
- Agent rules are in [`AGENTS.md`](../../AGENTS.md), and the git fence is in
  [`ai-guardrails.md`](ai-guardrails.md).

## Commands

`just --list` shows every recipe. The ones you need first:

```bash
just dev         # database, Redis, Celery and both dev servers
just be-test     # backend tests
just be-lint     # ruff check
just fe-test     # frontend unit tests
just fe-lint     # ESLint
just fe-build    # type-check and build
just fe-e2e      # end-to-end tests with a mocked API
```
