# Reinforcement learning (`src/rl/`)

Routes: `/rl`, and the behaviour-cloning entry on `/robotics`.

The sixth modality, and the first page whose subject is **a loop the user watches**: the
agent acts, the environment answers, and the Q-table's arrows turn around on screen while it
learns. No checkpoint, no download, nothing to dispose — the constraint that replaces model
size is the **environment**, which has to be written in TypeScript. See
[`docs/roadmaps/rl.md`](../roadmaps/rl.md).

- **The CPU is the answer, and it was measured, not assumed.** The roadmap handed the page
  a `DeviceStatus` "as `/tensor` does". Phase 0 of #51 (`rl/limits.ts`,
  `just fe-e2e-rl-phase0`) measured a Q-learning step at ~15 M/s and a 4→128→2 policy
  forward at ~400 k/s on the CPU, against ~66/s through `runMatmul` — flat across a 16×
  width change, because at batch 1 the GPU cost *is* the round trip. So `src/rl/` touches no
  GPU, and **`/rl` is three bands** like `/time-series-forecasting`, explaining the absent
  one in `no-load-band`. A band a roadmap assigns is a hypothesis.
- **The loop must yield a *macrotask*, or Stop cannot arrive.** A CPU loop that only awaits
  resolved promises never lets the event loop deliver a message, so `cancel` would queue
  behind the run it was meant to interrupt. `webgpu/worker.ts` gets away without it because
  its awaits are real GPU work; `session.ts` yields through a `MessageChannel`
  (`setTimeout(0)` clamps to 4 ms). Cancel and live controls are handled synchronously on
  arrival, and a Stop that beats its own run is remembered.
- **Post render state on a wall-clock interval, never per step** — measured at **50×**
  (32 ms vs 1614 ms for the same 230 956-step run). `session.test.ts` counts posts against
  steps. The speed dial is a **simulation** dial, not a frame rate.
- **A transferred buffer is gone.** The first `session.ts` put the last progress post's
  Q-table in the result as well; that post had *transferred* it, so the result could not be
  cloned and every run failed on its last line — in a real browser only. The unit harness
  passed because it handed objects by reference. It now does what `postMessage` does
  (`structuredClone(m, { transfer })`), and fails four tests on the old code. **A worker
  test harness that does not clone cannot see a transfer bug.**
- **Transcribe the environment, never invent it.** `envs/gridWorld.ts` is Gymnasium's
  FrozenLake letter for letter — maps, LEFT/DOWN/RIGHT/UP order, walls, the 100/200 time
  limits, and the slip rule (intended direction or either **perpendicular**, a third each,
  **never backwards**). A plausible variant makes every published comparison wrong with
  nothing on screen to say so. `terminated` and `truncated` stay separate: a learner
  bootstraps through a time limit and not through a hole.
- **Value iteration is the reference; a rising curve is not evidence.** A wrong Bellman
  update still finds the goal on a 4×4 grid. `valueIteration.ts` solves the MDP exactly and
  the tests compare entry for entry — deterministic to 10⁻³, slippery to 0.02 under
  Robbins–Monro step sizes (a constant α leaves noise of order α, and a tolerance loose
  enough for that passes a wrong update). The page runs the same check on the table in hand.
- **The agent and the environment must not share a random stream.** Found by that check:
  seeded alike, each action draw and the next slip were the *same number*, the dynamics
  stopped matching the model, and Q-learning converged — confidently, with a rising curve —
  to values **4× too high**. `QLearningRun` seeds the agent with `seed ^ 0x51ed27`, and a
  test pins the failure.
- **Ties go to the first action (`np.argmax`), and the ε = 0 lesson depends on it.** A cold
  table's greedy action is LEFT, into the wall, forever. Random tie-breaking (Gymnasium's
  tutorial) explores by accident and hides the lesson. The same rule makes a small
  *constant* ε useless — 0 goals in 2000 episodes at ε = 0.2 — so ε **decays** by default.
- **Defaults are per (map, slipperiness), swapped with the environment.** α = 0.5 suits a
  deterministic grid and hurts a slippery one; the 8×8 needs ~20 000 episodes and one seed in
  three never finds its goal, which the page leaves visible.
- **Only Train spends; two controls steer a run in progress.** The speed dial and a live ε
  change the behaviour of the loop already running — not a re-run — and live in RUN, saying
  so. Everything in SELECT is a choice. The Q-table is also rendered **as text**
  (`policy-grid`, `data-state`/`data-action`) so a spec can name an arrow the canvas hides.
- **`/graph`'s trio is the precedent, not `useModelWorker`**: `session.ts` +
  `trainRlInWorker` + `useRlTraining` (worker on the first Train, never on mount; rAF-batched;
  a history of one entry per configuration). Learners plug in through `stepper.ts`, one
  environment step at a time, so the loop never learns which algorithm it holds.
- **CartPole is pinned to a trajectory Gymnasium generated, not to our expectations.** A
  sign error in the pole update trains happily — the agent learns whatever physics it is
  given — so `scripts/make-cartpole-fixture.py` runs Gymnasium itself and `cartPole.test.ts`
  matches it to 12 decimals. The constants were verified against `cartpole.py` too
  (half-length 0.5, the falling step still pays 1, 500 is a truncation).
- **REINFORCE and Actor-Critic are one gradient with two weights**, `−(1/T)Σ wₜ log π`:
  the return Gₜ, or a GAE(λ) advantage against a critic. Each learner is checked by finite
  differences of its own loss, and "an exact critic gives zero advantage" is asserted as a
  property. They plug in through `stepper.ts` — no new worker, hook or protocol; the hook
  only gained `startAll` for "Run both" (sequential, one seed, Stop ends the queue).
- **Each algorithm has its own measured defaults, and "Run both" keeps them.** At
  Actor-Critic's rate REINFORCE collapses (79 ± 56, one seed at 9); at its own it is
  258 ± 34 against Actor-Critic's 500 ± 1. Normalising REINFORCE's returns lifts it to
  428 ± 20 — so that switch is off by default and says what it does. The page and its test
  assert a **spread across seeds**, never a per-seed winner.
- **Read the model card before writing the sentence.** §3.5's prose names the alignment
  method SmolLM2-360M-Instruct's card states — SFT then **DPO**, not PPO-style RLHF.
- **A caveat in OUTPUT's description must not squeeze the result.** The §3.4/§3.5 notes sit
  there only while there is no result, then move below it; left in place they pushed the
  page's own controls under the card edge, which the E2E spec caught.
- **`/robotics` is a pair from two catalogues in two workers**, and the roadmap's teardown
  advice was wrong for it. §3.6 asked for "`/pose`'s treatment: one combined size, and
  `Promise.allSettled` on teardown". The size half is right — `vision/grounding.ts` builds
  the pair *from* the shipped OWLv2 and Depth Anything entries, summing their measured
  `bytes` and intersecting their `backends`, so nothing can drift. The teardown half is
  not: `/pose` holds both models in **one** worker; here each half rides its own hook and
  worker (`/text-ranking`'s shape), so a throwing dispose cannot reach the other, and
  `useGrounding.test.ts` asserts that rather than adding an `allSettled` that could never
  fire. Depth is **inverse** and relative — the page reports an ordering, sampled as a
  median over the box's centre, never metres. **OWLv2's q8 export does not open on WASM**
  (`Cast(13) … /class_head/Cast`), which also breaks `/zero-shot-object-detection`'s CPU
  path; `just fe-e2e-robotics` needs a `shader-f16` GPU.
- **A failure you ship needs a control that succeeds.** `/robotics`' behaviour-cloning entry
  trains the same network, budget and seed on demonstrations that go round an obstacle both
  ways (the policy averages them and collides, 5 seeds in 6) *and* one way (it reaches,
  6 of 6), and shows the verdicts side by side — the failure alone is indistinguishable
  from a bug in the page. The test pins it at the **action field** (heading 0–10° off the
  obstacle against 16–39°), not only the rollout. And **check the demonstrator before the
  learner**: the first scripted expert cut a corner and 3 of its 20 demonstrations
  collided. It is a zero-byte entry beside the grounding pair; the route branches on
  `kind` and each view owns its hooks, so choosing it mounts no grounding worker.
- **Testing this category has four fixed shapes.** (1) **Every learner goes through the
  session**, not only its own class: `session.test.ts` drives Q-learning, REINFORCE,
  Actor-Critic and cloning through one harness that `structuredClone`s with `transfer`, so a
  render state that reuses or re-references a transferred buffer fails in Vitest instead of
  in a browser. (2) **Compare against an exact or outside reference** — value iteration for
  the Q-table, a Gymnasium-generated trajectory for CartPole, finite differences for every
  gradient — never "the curve went up". (3) **A canvas test asserts its accessible name**
  (the angle, the outcome, the map); the painting is unreachable in happy-dom, so the
  geometry lives in pure `*Geometry.ts` modules with their own tests. (4) **The E2E specs
  train for real and are not `@slow`** (`fe-e2e-rl`, `fe-e2e-cloning` run in `just fe-e2e`):
  nothing downloads and a run is a second, so asserting a named arrow, a return *band* and
  a failure-beside-its-control costs nothing. See `docs/guides/e2e-testing.md`.
