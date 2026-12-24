# AI Assistant Guardrails

How coding agents are fenced off in this repo, and why.

> **The rule in [`AGENTS.md`](../../AGENTS.md) is stricter than the permission config.** Agents
> run no git write commands. They make the change and give the user the commands. The config
> below still allows some local git verbs, so it is a second layer and not a licence to use them.

**The git setup matters more than the permission config.** Commits and branches are cheap and reversible.
The operations that lose work are force-pushes, `reset --hard`, `clean -f`, and pushing to a shared branch.

---

## 1. Git-side guardrails (these are the real protection)

- **Work on `develop`, never on `main`.** Every change is committed to `develop`. `main` is what has shipped.

  ```bash
  git branch --show-current          # not develop? switch, do not branch
  git switch develop
  git pull --ff-only                 # when a remote exists
  ```

- **Do not create a branch per issue.** The issues are phased plans that touch the same files (the sidebar
  taxonomy, the model catalogue, `useModelWorker`, the page-pattern shell) days apart, so the branches
  conflict with *each other*. Create a `feat/<topic>`, `fix/<topic>` or `chore/<topic>` branch only when the
  user **asks**: a spike to throw away, or work to review as its own pull request. It branches from
  `develop` and merges back into it.
- **An issue finishes on `develop`.** When every phase is ticked, tests are green and the commits are on
  `develop`, close it with `gh issue close <n> --comment "..."`. This runs without a prompt. **Closed = done
  and integrated on `develop`. On `main` = shipped.**
- **Merging to `main` is a release**, and it prompts:

  ```bash
  git switch main
  git merge --no-ff develop          # prompts: this is a release
  git push                           # prompts
  ```

  `--no-ff` keeps the issue's commits legible as one landing. Merge whole issues only. If `develop` holds
  half an issue, wait and do not cherry-pick. Never commit directly on `main`.
- **Enable branch protection on `main`** in GitHub, so a stray push cannot land unreviewed:

  ```bash
  gh api -X PUT repos/:owner/:repo/branches/main/protection \
    -F required_pull_request_reviews.required_approving_review_count=0 \
    -F enforce_admins=false \
    -F required_status_checks=null \
    -F restrictions=null
  ```

  > **Status (checked 2026-12-24):** not enabled on `bthek1/model_playground`. `main` has no branch
  > protection and no rulesets. Until it does, only §2 stands between an agent and `origin/main`.
- **Nothing is lost while it is in the reflog.** `git reflog` recovers a bad rebase, a lost commit or a
  clobbered branch. The exceptions are `git clean -f` (untracked files were never stored) and a force-push
  that drops commits nobody else fetched.
- **Commit or stash your own work before a session**, so your changes and the assistant's stay separate.
- **Run fully autonomous work in a worktree** (`git worktree add ../feature-x`), so the agent cannot touch
  your checked-out branch.

---

## 2. Permission config

It lives in [`.claude/settings.json`](../../.claude/settings.json) (project, committed). Personal overrides go
in `.claude/settings.local.json` (gitignored) or `~/.claude/settings.json` (global).

**Deny wins over ask, and ask wins over allow:**

| List | Contains | Effect |
|------|----------|--------|
| `allow` | `Bash(*)`, plus `git status` / `diff` / `log` / `add` / `commit` / `checkout -b` / `switch` / `stash` spelled out, plus `gh issue close` | Runs without a prompt |
| `ask` | `git push` / `rebase` / `merge`, `gh pr create\|merge`, `gh issue create\|edit`, `docker compose down`, `just down-v`, `just db-reset`, `just up-prod`, `just down-prod`, `just deploy`, `just prod-backup`, `docker compose -f docker-compose.prod.yml`, `rm -rf` | Prompts every time |
| `deny` | `git push --force` / `-f`, `git reset --hard`, `git clean`, `git branch -D`, `git checkout .` | Blocked outright |

- **`Bash(*)` stays**, because the dev loop (`just dev`, `just be-test`, `just fe-e2e`, `uv run …`, `npx …`)
  would otherwise prompt every few seconds. The explicit git entries are redundant under it. They keep the
  intent if someone narrows the wildcard.
- **The config allows a commit without a prompt, but the rule is that the user commits.** `AGENTS.md` asks
  agents to run neither a commit nor a push.
- **`gh issue close` is the one remote verb spelled out in `allow`.** It flips a flag that one
  click undoes. `gh issue create` and `gh issue edit` write content on the user's behalf, so they prompt.
- **The `git merge` prompt is the release gate.** The only merge here is `develop` → `main`.
- **Use the `prefix:*` form**, such as `Bash(git push:*)`. It has worked in every version.
- **Chained commands need each part to match.** `Bash(just *)` does not authorise
  `just fe-test && git push`.
- **A wrapper is a different command string.** `Bash(docker compose down:*)` does not match `just down-v`.
  `just down-v` runs `docker compose down -v`, and `just db-reset` depends on it, so both are in `ask` by
  name. Do the same for any new recipe that wraps something dangerous.

### The caveat that matters

**Pattern denies are bypassable.** `git push origin +main` is a force-push without the string `--force`, and
`git commit -m "..." --no-verify` does not prefix-match a `git commit --no-verify` rule. Rules stop
accidents, not a determined command line. §1 is the real protection. Rules that a pattern cannot express are
in [`AGENTS.md`](../../AGENTS.md).

### Attribution

Commits carry no AI attribution trailer. Claude Code adds `Co-Authored-By: Claude …` by default. To drop it,
set `"attribution": { "commit": "" }` in a settings file (`"includeCoAuthoredBy": false` is the deprecated
form).

---

## 3. Habits

- Ask for **small, logical commits**, and review `git diff` before you push.
- **Do not approve pushes reactively mid-session.** Read the diff first.
- Plans are GitHub issues (`gh issue create --label plan`). Creating and editing them prompts. Closing a
  finished one does not.
- Add a permission rule when you notice yourself approving the same prompt repeatedly, not in advance.
- **The working tree is shared, so commit by path.** Several sessions may use the same `develop` checkout. A
  bare `git commit` takes the whole index, including someone else's staged work. Use
  `git commit -- <paths>`. Check `git status` and `git log -3` first, because HEAD may have moved. If a
  commit sweeps in foreign changes, `git reset --soft HEAD~1` and recommitting by path undoes it without
  disturbing their staging.
