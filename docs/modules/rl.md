# Reinforcement learning (`src/rl/`)

Routes: `/rl` and `/robotics`.

The subject is **a loop the user watches**. Nothing downloads on `/rl`. The constraint is the
**environment**, which has to be written in TypeScript. The measurements, defaults tables and model
sizes are in [`docs/roadmaps/rl.md`](../roadmaps/rl.md).

## The loop and its worker

- **`src/rl/` touches no GPU.** At batch 1 the GPU cost *is* the round trip: a 4→128→2 forward runs
  at ~400 k/s on the CPU against ~66/s through `runMatmul` (roadmap §0). So `/rl` has three bands and
  explains the absent one in `no-load-band`.
- **Yield a *macrotask* between slices, or Stop cannot arrive.** A loop that only awaits resolved
  promises never lets the event loop deliver a message. `session.ts` yields through a
  `MessageChannel`, because `setTimeout(0)` clamps to 4 ms. `webgpu/worker.ts` is safe only because
  its awaits are real GPU work.
- **Handle cancel and live controls synchronously on arrival.** Remember a Stop that beats its own run.
- **Post render state on a wall-clock interval, never per step.** Posting per step is **50×** slower
  (1614 ms against 32 ms for 230 956 steps). `session.test.ts` counts posts against steps.
- **The speed dial is a simulation dial, not a frame rate.**
- **Never reference a buffer after you transfer it.** A result that reused the last progress post's
  Q-table could not be cloned, and every run failed on its last line, in a real browser only.
- **A worker test harness must clone.** Use `structuredClone(m, { transfer })`, as `session.test.ts`
  does. A harness that passes objects by reference cannot see a transfer bug.
- **Follow `/graph`'s trio, not `useModelWorker`:** `session.ts`, `trainRlInWorker` and
  `useRlTraining`. The worker starts on the first Train, never on mount. Updates are rAF-batched, and
  history holds one entry per configuration.
- **Learners plug in through `stepper.ts`,** one environment step at a time. A new algorithm needs no
  new worker, hook or protocol. `startAll` drives "Run both": sequential, one seed, and Stop ends the
  queue.

## Environments

- **Transcribe the environment. Never invent it.** `envs/gridWorld.ts` copies Gymnasium's FrozenLake:
  maps, LEFT/DOWN/RIGHT/UP order, walls, the 100/200 time limits and the slip rule. A slip goes in the
  intended direction or either **perpendicular**, a third each, and **never backwards**. A plausible
  variant makes every published comparison wrong with nothing on screen to say so.
- **Keep `terminated` and `truncated` separate.** A learner bootstraps through a time limit and not
  through a hole or a fall. Tests pin both.
- **CartPole is pinned to a trajectory that Gymnasium generated.** A sign error in the pole update
  still trains happily. `scripts/make-cartpole-fixture.py` runs Gymnasium, and `cartPole.test.ts`
  matches it to 12 decimals.

## Learners

- **A rising curve is not evidence.** A wrong Bellman update still finds the goal on a 4×4 grid.
  `valueIteration.ts` solves the MDP exactly, and the tests compare entry for entry: to 10⁻³ on the
  deterministic grid, to 0.02 on the slippery one. The slippery test needs Robbins–Monro step sizes,
  because a constant α leaves noise large enough to hide a wrong update.
- **The agent and the environment must not share a random stream.** Seeded alike, each action draw
  equals the next slip, and Q-learning converges confidently to values **4× too high**.
  `QLearningRun` seeds the agent with `seed ^ 0x51ed27`, and a test pins the failure.
- **Ties go to the first action (`np.argmax`).** A cold greedy agent then walks LEFT into the wall
  forever, which is the ε = 0 lesson. Random tie-breaking, as in Gymnasium's tutorial, hides it.
- **ε decays by default.** Under that tie rule a constant ε = 0.2 reached 0 goals in 2000 episodes.
- **Defaults belong to each (map, slipperiness) pair and to each algorithm.** Swap them with the
  selection. α = 0.5 suits a deterministic grid and hurts a slippery one. At Actor-Critic's learning
  rate REINFORCE collapses. "Run both" keeps each algorithm's own rate.
- **Check every gradient by finite differences of its own loss.** A sign or 1/T error is absorbed into
  the learning rate. Also assert that an exact critic gives zero advantage.
- **Assert a spread across seeds, never a per-seed winner.** RL does not promise one.

## The `/rl` page

- **Only Train and "Run both" spend.** Everything in SELECT is a choice. The speed dial and the live ε
  steer the run in progress without restarting it. They sit in RUN and say so.
- **Render the Q-table as text too** (`policy-grid`, `data-state`, `data-action`), so a spec can name
  an arrow that the canvas hides.
- **Move a caveat below the result once a result exists.** Left in OUTPUT's description, the notes on
  Decision Transformer and LLM alignment pushed the page's controls under the card edge.
- **Read the model card before writing the sentence.** SmolLM2-360M-Instruct was aligned with SFT then
  **DPO**, not PPO-style RLHF.

## `/robotics`: grounding

- **`vision/grounding.ts` builds the pair *from* the shipped OWLv2 and Depth Anything entries.** It
  sums their `bytes` and intersects their `backends`, so nothing can drift. Do not restate either.
- **Each half has its own hook and worker** (`/text-ranking`'s shape), so progress goes through
  `combineProgress`. Do not add `/pose`'s `Promise.allSettled` teardown: it is for two models in *one*
  worker. `useGrounding.test.ts` asserts that a throwing teardown cannot reach the other half.
- **Depth is inverse and relative: a big value is near.** Report an ordering, never metres. Sample the
  median over the box's central region. The centre pixel of a thin object is often the wall behind it.
- **OWLv2 scores labels, not sentences.** The page flags a phrase of more than four words.
- **OWLv2's q8 export does not open on WASM** (`Cast(13)` at `/class_head/Cast`). This also breaks
  `/zero-shot-object-detection`'s CPU path. `just fe-e2e-robotics` needs a `shader-f16` GPU and skips
  without one.

## `/robotics`: behaviour cloning

- **A failure you ship needs a control that succeeds.** The page trains the same network, budget and
  seed on demonstrations that pass an obstacle both ways (collides, 5 seeds in 6) *and* one way
  (reaches, 6 of 6). The failure alone looks like a bug in the page.
- **Pin the claim at the action field, not only the rollout:** heading 0–10° off the obstacle against
  16–39°. A rollout can fail for another reason.
- **Check the demonstrator before the learner.** The first scripted expert cut a corner, and 3 of its
  20 demonstrations collided.
- **It is a zero-byte entry beside the grounding pair.** The route branches on `kind`, and each view
  owns its hooks, so choosing it mounts no grounding worker.

## Testing

- **Drive every learner through the session,** not only its own class. That is where a transferred
  buffer fails.
- **Compare against an exact or outside reference:** value iteration, a Gymnasium trajectory or finite
  differences.
- **A canvas test asserts the accessible name.** happy-dom cannot reach the painting, so the geometry
  lives in pure `*Geometry.ts` modules with their own tests.
- **The E2E specs train for real and are not `@slow`.** `fe-e2e-rl` and `fe-e2e-cloning` run in
  `just fe-e2e` and take seconds. See [`e2e-testing.md`](../guides/e2e-testing.md).
