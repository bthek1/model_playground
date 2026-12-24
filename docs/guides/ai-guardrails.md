# AI Assistant Guardrails

How Claude Code (and any other agent) is fenced off in this repo, and why the fence is
shaped the way it is.

> **The rule in [`AGENTS.md`](../../AGENTS.md) is stricter than the permission config.** Agents
> run no git write commands. They make the change and give the user the commands. The config
> below still allows some local git verbs, so it is a second layer and not a licence to use them.

The short version: **the git setup matters more than the permission config.** Commits and
branches are cheap and reversible. The only operations that actually lose work are
force-pushes, `reset --hard`, `clean -f`, and pushing to a shared branch. Fence those off
first.

---

## 1. Git-side guardrails (these are the real protection)

- **Work on `develop`, never on `main`.** `develop` is the integration branch: every change,
  whoever writes it, is committed there. `main` is what has shipped.
- **Do not create a branch per issue.** This was the previous rule and it did not survive
  contact with the work. The issues here are phased plans — a category roadmap, a task page,
  a runtime change — and they touch the same handful of files (the sidebar taxonomy, the model
  catalogue, `useModelWorker`, the page-pattern shell) days apart. Branch per issue and the
  branches conflict with *each other*, not with `main`, so every merge became a rebase of
  work that was never in dispute. One integration branch removes the whole class of conflict.

  ```bash
  git branch --show-current          # not develop? switch — don't branch
  git switch develop
  git pull --ff-only                 # when a remote exists
  ```

  A `feat/<topic>` / `fix/<topic>` / `chore/<topic>` branch is still the right shape when you
  **ask** for one: a spike you expect to throw away, or work that has to be reviewed as a pull
  request on its own. It branches from `develop`, and merges back into it.
- **An issue finishes on `develop`; `main` is a release.** Every phase ticked, tests green and
  the commits on `develop` — the issue is done and gets closed, unattended:

  ```bash
  gh issue close <n> --comment "..."   # runs without a prompt
  ```

  Shipping it is a separate step, and that one prompts:

  ```bash
  git switch main
  git merge --no-ff develop          # prompts — this is a release
  git push                           # prompts
  ```

  `--no-ff` keeps the issue's commits legible as one landing. Merge whole issues only: half an
  issue sitting on `develop` is a reason for the merge to wait, not a reason to cherry-pick.
  Nothing is ever committed directly on `main`.

  Splitting the two changes what "closed" means, and it is worth holding onto: **closed = done
  and integrated on `develop`**, **on `main` = shipped**. They were one event only because the
  close used to need a human at the keyboard.
- **Enable branch protection on `main`** in GitHub so even a stray push can't land
  unreviewed. This is a repo-settings change, not something in this file:

  ```bash
  gh api -X PUT repos/:owner/:repo/branches/main/protection \
    -F required_pull_request_reviews.required_approving_review_count=0 \
    -F enforce_admins=false \
    -F required_status_checks=null \
    -F restrictions=null
  ```

  > **Status:** not yet enabled on `bthek1/model_playground` — `main` has no branch
  > protection and no rulesets. Until it is, §2 is the only thing standing between an
  > agent and `origin/main`, and the `develop`-only rule above is a convention rather than
  > something the remote enforces.
- **Nothing is lost while it's in the reflog.** `git reflog` recovers from almost any local
  mistake — a bad rebase, a lost commit, a clobbered branch. The exceptions are
  `git clean -f` (untracked files were never in the object store) and a force-push that
  drops commits nobody else fetched.
- **Commit or stash your own work before starting a session**, so there is a clean line
  between your changes and the assistant's.
- **Fully autonomous runs go in a worktree** — `git worktree add ../feature-x` — so the
  agent cannot touch your checked-out branch at all.

---

## 2. Permission config

Lives in [`.claude/settings.json`](../../.claude/settings.json) (project, committed).
Personal overrides go in `.claude/settings.local.json` (gitignored) or
`~/.claude/settings.json` (global).

**Deny wins over ask, ask wins over allow**, so the shape is a broad allow plus targeted
`ask`/`deny` rules:

| List | Contains | Effect |
|------|----------|--------|
| `allow` | `Bash(*)`, plus the read-only and local git verbs spelled out, plus `gh issue close` | Runs without a prompt |
| `ask` | `git push` / `rebase` / `merge`, `gh pr create\|merge`, `gh issue create\|edit`, `docker compose down`, `just down-v`, `just db-reset`, `just up-prod`, `just down-prod`, `just deploy`, `just prod-backup`, `docker compose -f docker-compose.prod.yml`, `rm -rf` | Prompts every time |
| `deny` | `git push --force` / `-f`, `git reset --hard`, `git clean`, `git branch -D`, `git checkout .` | Blocked outright |

Notes on the shape:

- **`Bash(*)` stays** because the local dev loop (`just dev`, `just be-test`, `just fe-e2e`,
  `uv run …`, `npx …`) is otherwise a prompt every few seconds. The explicit git entries in
  `allow` are redundant under `Bash(*)` — they are there so the intent survives if anyone
  later narrows the wildcard. If you want to try allow-list-only for a week, delete
  `Bash(*)` and add rules back as you notice yourself approving the same prompt repeatedly.
- **The config allows a commit without a prompt, but the rule is that you commit.** A commit on
  `develop` is recoverable and a push is outward-facing, which is why only the push prompts.
  `AGENTS.md` asks agents not to run either.
- **`gh issue close` is the one remote verb in `allow`, and the asymmetry is the point.**
  `gh issue create` and `gh issue edit` write content on the user's behalf and stay in `ask`;
  closing writes none — it flips a flag that one click in the GitHub UI flips back. Gating it
  optimised against the wrong failure: the thing that actually goes wrong is finished work
  sitting open because nobody was there to approve a prompt.
- **`git merge` prompts, and that prompt is the release gate.** Under this workflow the only
  merge is `develop` → `main`, which is the moment an issue's work becomes
  what has shipped. It is confirmed every time, deliberately.
- **Use the `prefix:*` form.** `Bash(git push:*)` is the syntax that has worked in every
  version. `*` matching any text (`Bash(git *)`) works in current builds, but `:*` is the
  safer bet.
- **Chained commands need each part to match.** Claude Code parses shell operators, so
  `Bash(just *)` does not authorise `just fe-test && git push`.
- **A wrapper is a different command string.** `Bash(docker compose down:*)` does not match
  `just down-v`, even though that recipe runs exactly that. This repo's `justfile` hides two
  volume-destroying commands behind recipes (`just down-v`, `just db-reset` — both run
  `docker compose down -v`), so those recipe names are listed in `ask` in their own right. Any
  new recipe that wraps something dangerous needs the same treatment.

### The caveat that matters

**Pattern denies are bypassable in principle.** `git push origin +main` is a force-push
without the string `--force`, and `git commit -m "..." --no-verify` doesn't prefix-match a
`git commit --no-verify` rule. Rules stop accidents, not a determined command line — which
is exactly why §1 (branch protection, working on `develop`, the reflog) is the real
protection and this section is the convenience layer. Prose rules for things a pattern cannot express are
in [`AGENTS.md`](../../AGENTS.md).

### Attribution

Commits carry no AI attribution trailer. Claude Code adds `Co-Authored-By: Claude …` by
default. To drop it, add
`"includeCoAuthoredBy": false` to a settings file (or set `"attribution": { "commit": "" }`,
the non-deprecated form).

---

## 3. Habits

- Ask for **small, logical commits** and review `git diff` (or the PR) before pushing.
- **Don't approve pushes reactively mid-session.** A push prompt is the one place where
  reading the diff first is worth the interruption — that's why it's in `ask` rather than
  `allow`.
- Plans are GitHub issues (`gh issue create --label plan`). Creating and editing them prompts,
  because that writes content on your behalf; **closing a finished one does not** — an issue
  whose work is on `develop` is closed straight away, with a comment saying what landed.
- Add rules when you notice yourself approving the same prompt repeatedly, not in advance.
- **The working tree is shared, so commit by path.** Several assistant sessions and you
  may be working in the same `develop` checkout at once. One of them may have staged a
  deletion, and another may commit files mid-task. A bare `git commit` takes the whole index,
  including someone else's staged work, so commit with an explicit pathspec
  (`git commit -- <paths>`, which leaves other staged changes alone). Check
  `git status` and `git log -3` first, because HEAD may have moved underneath it. If a commit
  sweeps in foreign changes, `git reset --soft HEAD~1` and recommitting by path undoes it
  without disturbing their staging. It happened during #58.
