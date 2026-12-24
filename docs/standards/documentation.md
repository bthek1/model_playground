# Documentation and planning

How knowledge is recorded in this repo. `docs/` is the source of truth, and it changes in the
same commit as the code it describes.

## Where things go

| Folder | Holds |
|---|---|
| `docs/standards/` | Conventions, the API contract, the task page contract, the visualization standard |
| `docs/guides/` | Step-by-step procedures: setup, deployment, adding a model, testing |
| `docs/explanations/` | Concepts, design rationale and background |
| `docs/modules/` | What each module has settled: its rules, its traps and the measurements behind them |
| `docs/roadmaps/` | One file per task category that has a shipped route |

Agent rules live in the root `AGENTS.md`. `CLAUDE.md` only imports it. Keep `AGENTS.md` to rules
and pointers, and put detail in the folders above.

## When to update what

| Change | Update |
|---|---|
| An endpoint is added or changed | `docs/standards/api-contracts.md` |
| A module gains a rule, a trap or a measurement | Its page in `docs/modules/` |
| A new Django app or frontend module | An explanation or guide, and the table in `AGENTS.md` |
| Setup steps change | `docs/guides/local-setup.md` |
| An architecture or design decision | An ADR (architecture decision record) in a GitHub issue labelled `plan` |
| You find an outdated statement | Fix it in the same change |

## Writing style

- Write for the next developer. Assume no prior context.
- Use plain, direct language and define jargon.
- Use code blocks for commands and tables for fields, endpoints and variables.
- Keep guides step by step. Explanations can be narrative, but keep them short.
- Do not copy a compose file or config file into prose. Link to it.

## API contract entries

Each entry in `api-contracts.md` states:

- the HTTP method and path
- the authentication requirement (public or `IsAuthenticated`)
- the request body: field names, types, required or optional
- the response: field names, types and status codes
- the error responses: status code and message structure

## Plans

A feature that touches more than one file needs a plan before the work starts. The plan is a
**GitHub issue**, never a file. There is no `docs/plans/` folder. Do not create one.

| Stage | Meaning | Command |
|---|---|---|
| Open, `plan` label | Draft or in progress | `gh issue create --label plan --title "Plan: <Feature>" --body-file <file>` |
| Checkboxes ticked | Progress is visible on the issue | `gh issue edit <n> --body-file <file>` |
| Closed | Every phase is done, tests pass, and the commits are on `develop` | `gh issue close <n> --comment "<what landed>"` |
| Merged to `main` | The work has shipped. This is a release, separate from the issue | `git switch main && git merge --no-ff develop` |

- Write the body to a scratch file and pass it with `--body-file`. Do not commit the scratch file.
- Each phase leaves the repo working and tested.
- After each phase, comment with what was found and tick its boxes.
- Closed issues are the record. Never delete them.

### Template

```markdown
## Goal
One paragraph describing what this plan achieves and why.

## Background
Context and motivation. What problem does this solve?

## Phases

### Phase 1: <Name>
- [ ] Task 1
- [ ] Task 2

### Phase 2: <Name>
- [ ] Task 3

## Testing
- Unit tests: what to cover
- Integration tests: what to cover
- Manual verification steps

## Risks & Notes
Any known risks, open questions, or decisions deferred.
```

## Roadmaps

An issue labelled `roadmap` is the research for one task category. It is not a plan, and it stays
open while the category has no page.

When the category's first route ships, the roadmap starts to document shipped code. Move it to
`docs/roadmaps/<category>.md`, turn its `blob/main` URLs into relative links, and close the issue
with a comment that names the file. `docs/roadmaps/audio.md` is the example.
