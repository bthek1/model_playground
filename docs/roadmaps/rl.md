# Reinforcement Learning in the Browser (CPU, on purpose)

> The **Reinforcement Learning** category of
> [`taskTaxonomy.ts`](../../frontend/src/components/layout/taskTaxonomy.ts): what runs client-side, and
> on what. No Python server, and mostly no checkpoint. This file is the record. The rules are in
> [`modules/rl.md`](../modules/rl.md). It began as issue
> [#6](https://github.com/bthek1/model_playground/issues/6).

| Roadmap section | Route | Status |
|---|---|---|
| Tabular Q-Learning (§3.1) | [`/rl`](../../frontend/src/routes/rl.tsx) | **Shipped**: FrozenLake, checked against value iteration ([#51](https://github.com/bthek1/model_playground/issues/51)) |
| REINFORCE (§3.2) | `/rl` | **Shipped**: CartPole, pinned to Gymnasium's own trajectory ([#52](https://github.com/bthek1/model_playground/issues/52)) |
| Actor-Critic (§3.3) | `/rl` | **Shipped**: the head-to-head, one seed, "Run both" ([#52](https://github.com/bthek1/model_playground/issues/52)) |
| Decision Transformer (§3.4) | - | **Prose, on `/rl`**: no ONNX export *and* MuJoCo ([#52](https://github.com/bthek1/model_playground/issues/52)) |
| RL for Language Models (§3.5) | - | **Prose, on `/rl`**: linked to `/text-generation` ([#52](https://github.com/bthek1/model_playground/issues/52)) |
| Robotics: grounding (§3.6) | [`/robotics`](../../frontend/src/routes/robotics.tsx) | **Shipped**: OWLv2 + Depth Anything V2, one pair in two workers ([#53](https://github.com/bthek1/model_playground/issues/53)) |
| Robotics: behaviour cloning (§3.6) | `/robotics` | **Shipped**: the multimodality failure beside its control ([#54](https://github.com/bthek1/model_playground/issues/54)) |

**The category is complete as scoped: 2 of 2 taxonomy rows.**

An RL page has **a loop the user can watch**. The agent acts, the environment responds and the return
goes up, all on a canvas while it happens. The models are tiny: a FrozenLake Q-table is 64 numbers, and
a CartPole policy is two dense layers. The constraint is the **environment**. Gymnasium is Python and
MuJoCo is a native engine, so each environment has to be rewritten in TypeScript.

---

## The feasibility bar this file is filtered by

1. **It runs client-side**, not necessarily on the GPU (§0).
2. **Its cheapest usable checkpoint is under ~500 MB**, measured off the Hub. Only §3.6's grounding half
   downloads anything, and both of its models were already shipped.

**No pretrained policy is worth loading** (checked against the Hub 2026-09-26). The Hub has dozens of
ONNX policies under `reinforcement-learning`, and **every one is a Unity ML-Agents export**
(`ThomasSimonini/MLAgents-Pyramids` ships `Pyramids.onnx`). Its environment is a Unity build, and its
input is that build's sensor layout. Checkpoints for environments we *can* port are pickles:
`sb3/ppo-CartPole-v1` publishes `ppo-CartPole-v1.zip` and `policy.pth`, and no ONNX. So question 1 of
[`adding-a-task-page.md`](../guides/adding-a-task-page.md) §0 fails either way, and **this category
trains in the tab.**

---

## 0. The measurement that shaped the module: does an RL step belong on the GPU?

Steps per second in Chromium, with the GPU column through `linearModel.ts`'s real `runMatmul`. The spec
is [`rl-phase0.spec.ts`](../../frontend/e2e/specs/webgpu/rl-phase0.spec.ts), run by
`just fe-e2e-rl-phase0`.

| what | CPU | GPU (SwiftShader) |
|---|---|---|
| Q-learning step, 8×8 table | 14 800 000 | - |
| 1×1 matmul, write → dispatch → read | - | 129 |
| act, 4→32→2, batch 1 | 1 190 000 | 67 |
| act, 4→128→2, batch 1 | 399 000 | 66 |
| act, 4→512→2, batch 1 | 111 000 | 66 |
| update, 4→32→2, batch 200 | 4 049 | 26 |
| update, 4→128→2, batch 200 | 1 141 | 24 |
| update, 4→512→2, batch 200 | 286 | 17 |

SwiftShader is a software rasteriser, so the GPU column is **not** a real GPU's speed. But **it is flat
across a 16× change in width**, because at batch 1 it measures the round trip and not the arithmetic. A
real device with a generous 0.1 ms round trip needs two per action: ≤ 5 000 steps a second, still 20×
behind the CPU's *worst* row. A GPU could plausibly win only the batch-200 update at width 512, which
runs once per episode behind a rollout that dominates it.

**Decisions, recorded in [`rl/limits.ts`](../../frontend/src/rl/limits.ts):**

1. **`src/rl/` touches no GPU at all.** The CPU is the right answer, not a fallback.
2. **`/rl` has no LOAD band.** There is nothing to download and no GPU question for `DeviceStatus` to
   answer. See [`model-page-pattern.md`](../standards/model-page-pattern.md) §7.

**The message cost.** The same 3000-episode run of the slippery 8×8 took **32 ms** posting its render
state at 60 Hz (2 posts), and **1614 ms** posting after each of its 230 956 steps: **50×**.

---

## 1. The core stack

Plain TypeScript, with nothing to install:

| Module | What it is |
|---|---|
| [`types.ts`](../../frontend/src/rl/types.ts) | the `Env` interface, the request, the worker protocol |
| [`envs/gridWorld.ts`](../../frontend/src/rl/envs/gridWorld.ts) | FrozenLake, transcribed from Gymnasium |
| [`qLearning.ts`](../../frontend/src/rl/qLearning.ts) | the Q-table, ε-greedy, the update rule, the ε schedule |
| [`valueIteration.ts`](../../frontend/src/rl/valueIteration.ts) | the **exact** Q\*, the learner's reference |
| [`stepper.ts`](../../frontend/src/rl/stepper.ts) | the seam between a learner and the loop that drives it |
| [`session.ts`](../../frontend/src/rl/session.ts) | the pure worker-side handler: pacing, throttled posting, Stop |
| [`rl.worker.ts`](../../frontend/src/rl/rl.worker.ts) + [`client.ts`](../../frontend/src/rl/client.ts) | the thin wrapper and the `{ promise, cancel, control }` handle |
| [`policyNet.ts`](../../frontend/src/rl/policyNet.ts) | a two-layer tanh network, forward and backward by hand |
| [`limits.ts`](../../frontend/src/rl/limits.ts) | §0's numbers and the caps they set |

Plus [`hooks/useRlTraining.ts`](../../frontend/src/hooks/useRlTraining.ts), shaped on
`useGraphTraining`, and [`components/rl/`](../../frontend/src/components/rl/) for the canvas and the
return chart. `useModelWorker` is request/response over a downloaded model, so it does not fit here.

**No WGSL in `src/rl/`, and no ML framework in `src/webgpu/`.** `policyNet.ts` reuses `linearModel.ts`'s
`cpuMatmul` and `LinearTrainer.softmaxRows`.

---

## 2. The environment is the work

The algorithms are short. The environments are what Gymnasium provided for free.

- **A grid world** (FrozenLake): §3.1.
- **CartPole**, four state variables and one Euler step: §3.2 and §3.3.
- **A 2-D reaching task** for the robotics page: §3.6.

**MuJoCo does not port.** Decision Transformer's `hopper-medium-v2` needs it.

The transcription rules, `terminated` against `truncated`, and the macrotask yield are in
[`modules/rl.md`](../modules/rl.md#environments).

---

## 3. Task by task

### 3.1 Tabular Q-Learning: shipped

The Q-table is drawn **over the grid**: an arrow per cell at the argmax action, shaded by value and
repainted at most 60 times a second. The arrows turn around as reward propagates backward.

**Value iteration is the reference.** The tests and the page both compare against it: "agrees with value
iteration's exact optimal policy in 11 of 11 cells".

**A shared random stream broke it once.** With one seed for agent and environment, Q(0, ·) reached
≈ 0.29 against Q\* ≈ 0.07, with a rising curve.

**Exploration, measured on the deterministic 4×4 at α = 0.5:**

- "Set ε to 0 and the agent never finds the goal": the cold agent walks into the wall for ever.
- ε = 0.2 held for 2000 episodes reaches the goal **zero** times. The next greedy step undoes each
  exploratory one.
- A linear decay from 1 to 0.05 over the first 80% of the run finds it within ~170 episodes on every
  seed tried, and ends on the exact optimal policy.

**Defaults per (map, slipperiness):** on the slippery 4×4, α = 0.5 ended with 8–9 of 11 cells optimal and
α = 0.1 with 10–11. The 8×8 needs ~20 000 episodes to find its goal, and at α = 0.5 one seed in three
**never** does. The page leaves that visible, because sparse reward is a real failure mode.

The page defaults to 3000 steps a second, slow enough to watch. At "max" a thousand episodes take
milliseconds.

### 3.2 REINFORCE, the policy gradient in its rawest form: shipped

**CartPole's constants** in [`envs/cartPole.ts`](../../frontend/src/rl/envs/cartPole.ts) were checked
against `cartpole.py` in Gymnasium 1.3.0: gravity 9.8, cart 1.0, pole 0.1, **half**-length 0.5, force
10, τ 0.02, Euler, ±12°, ±2.4 m, reward 1 *including* the falling step, and a 500-step cap.
[`make-cartpole-fixture.py`](../../frontend/scripts/make-cartpole-fixture.py) runs Gymnasium from a fixed
state and action sequence, and `cartPole.test.ts` matches it step for step until the pole falls.

**The policy network** is 4 → hidden → 2 with tanh. The loss is `−(1/T) Σ wₜ log π(aₜ|sₜ)`. Its gradient
with respect to the logits is the cross-entropy gradient scaled by the weight. REINFORCE's weight is the
discounted return Gₜ.

**The variance is on screen.** The raw per-episode return is drawn with its running mean, and the
scoreboard shows the mean weight on ∇log π: |Gₜ| for REINFORCE, |Aₜ| for Actor-Critic.

**Return normalisation is off by default.** It is a crude baseline that buys most of what the critic does
(§3.3's table), and the page says so beside the switch.

### 3.3 Actor-Critic, the same gradient with far less variance: shipped

The weight is a GAE(λ) advantage against a separate value network. It bootstraps through CartPole's
500-step **truncation** and not through a **fall**.

Measured defaults (400 episodes, hidden 32, γ 0.99, mean of the last 50 episodes over seeds 1–6, recorded
in [`policyGradient.ts`](../../frontend/src/rl/policyGradient.ts)):

| configuration | final return |
|---|---|
| REINFORCE, lr 0.01 | 79 ± 56, one seed ends at 9 |
| REINFORCE, lr 0.003 (**default**) | 258 ± 34 |
| REINFORCE, lr 0.003, normalised returns | 428 ± 20 |
| Actor-Critic, lr 0.01, critic 0.01, λ 0.95 | 479 ± 46 |
| Actor-Critic, lr 0.01, critic 0.03, λ 0.9 (**default**) | 500 ± 1 |

"Run both" gives each algorithm its own rate and shares everything else, including the seed. The page
keeps one history entry per (algorithm, seed) and tabulates mean, standard deviation and range. The unit
test asserts only that Actor-Critic's spread across four seeds is narrower. In Chromium at seed 1:
REINFORCE 354, Actor-Critic 500, both in about a second at full speed.

### 3.4 Decision Transformer: prose, on the page

`edbeeching/decision-transformer-gym-hopper-medium` publishes `config.json`, `pytorch_model.bin`,
`README.md` and `replay.mp4` only (checked 2026-09-26). It lacks an export *and* needs MuJoCo, which is
the more final of the two. `/rl` says both and explains the framing: a small GPT that reads
(return-to-go, state, action) triples.

### 3.5 RL for Language Models: prose, on the page

The policy is an LLM, the reward model is another, and one optimisation step is a cluster job. The page
links to `/text-generation`, whose entries differ in exactly this way. It names the method on the model
card: SmolLM2-360M-Instruct was tuned with supervised fine-tuning and then **DPO** on UltraFeedback, not
PPO-style RLHF.

### 3.6 Robotics: the perception half shipped

**Grounding an instruction in what the camera sees.** Type "a car", point the camera or drop an image,
and the page returns a box from an open-vocabulary detector and a *relative* distance from a depth model,
then names the nearest match.

| Upstream (PyTorch) | Browser model | WebGPU | WASM |
|---|---|---|---|
| `google/owlv2-base-patch16-ensemble` | `Xenova/owlv2-base-patch16-ensemble` | 307 904 711 | 155 312 754 |
| `depth-anything/Depth-Anything-V2-Small-hf` | `onnx-community/depth-anything-v2-small` | 49 642 442 | 27 258 801 |
| **the pair** | | **357.5 MB** | **182.6 MB** |

- **It downloads nothing new.** [`vision/grounding.ts`](../../frontend/src/vision/grounding.ts) composes
  the pair from the entries on `/zero-shot-object-detection` and `/depth`. A test asserts the byte sum,
  because it is also the progress bar's denominator.
- The pair is past `LARGE_MODEL_BYTES` on WebGPU, so the warning fires. It is under
  `HEAVY_MODEL_BYTES`, so there is no second opt-in. Tests pin both.
- [`groundingDepth.ts`](../../frontend/src/vision/groundingDepth.ts) returns an **ordering** and the raw
  value. The direction comes from the catalogue (`DepthModel.metric`).
- The score threshold re-derives from the boxes in hand. The camera path keeps one frame in flight.
- The control half mostly does not port, and OUTPUT says so before a result exists. Cloning on real data
  needs demonstrations, `lerobot/pusht` needs a simulator, and action chunking is about real hardware
  latency.

**Open defect: OWLv2's q8 export does not open on WASM.** The session fails with
`Could not find an implementation for Cast(13) node with name '/class_head/Cast'`, and
`/zero-shot-object-detection`'s `@slow` spec fails the same way. The entry declares no `backends`, so both
pages offer a CPU path that downloads 155 MB and then cannot run.

#### The control half: behaviour cloning's multimodality failure (shipped)

A second entry in the `/robotics` picker: a toy two-link arm
([`envs/reacher2d.ts`](../../frontend/src/rl/envs/reacher2d.ts)), a scripted demonstrator
([`demos.ts`](../../frontend/src/rl/demos.ts)) that passes over or under an obstacle, and a policy cloned
from it in the tab ([`behaviourCloning.ts`](../../frontend/src/rl/behaviourCloning.ts)). Trained on both
ways round, a mean-squared-error policy learns their **average**, straight through the obstacle. That is
the motivation for action chunking and diffusion policies, which the page names and does not show.

It is a zero-byte entry (`bytes: { webgpu: 0, wasm: 0 }`, no repo) beside the 357 MB pair. LOAD is
answered at once and still renders.

Measured over seeds 1–6 (hidden 64, 100 epochs, lr 0.01, 20 demonstrations, ~0.4 s a run):

| Demonstrations | Heading off the obstacle's centre | Rollout |
|---|---|---|
| both ways round | **0–10°** | **collides 5 times in 6** |
| one way round (control) | **16–39°** | **reaches 6 of 6** |

One bimodal seed in six got through, so the page's verdict is reached / collided / stalled and not a
promised crash. The test pins the action field across four seeds, and the rollouts at seed 1.

- **The demonstrator is tested before any learning.** Every demonstration must reach the target at four
  obstacle offsets and stay on its own side of the centre line. The first version turned 0.15 m early
  and passed 0.29 m from the centre of an obstacle of radius 0.30.
- **Scaling is fitted on the demonstrations only and travels with the policy,** packed with the weights.
- **Only the hand collides.** The links pass through, and the page says so beside the drawing.

---

## 4. Feasibility summary

| Piece | In-browser? | How | Runs on | If not |
|---|---|---|---|---|
| **Tabular Q-Learning** | **Shipped** | a `Float32Array` plus a grid world | CPU, in a worker | - |
| **REINFORCE** | **Shipped** | 2-layer MLP, trained in a worker | CPU (§0) | - |
| **Actor-Critic** | **Shipped** | as above, two networks | CPU (§0) | - |
| **Algorithm head-to-head** | **Shipped** | same seed, two curves, a spread across seeds | CPU (§0) | - |
| **Decision Transformer** | No, prose on `/rl` | no ONNX weights, and MuJoCo | - | export it, and replace the env |
| **RL for LLMs** | No, prose on `/rl` | - | - | prose, plus `/text-generation` |
| **Behaviour cloning** (Robotics) | **Shipped**, toy env only | 2-D reaching task in TypeScript | CPU, in a worker | `lerobot` datasets to a server |
| **The multimodality failure** (Robotics) | **Shipped**, with its control | the toy env above, both mixes at one seed | CPU, in a worker | - |
| **Grounding an instruction** (Robotics) | **Shipped** | OWLv2 plus Depth Anything V2, two workers | WebGPU (OWLv2 has no working WASM path) | - |

Rule of thumb: **the algorithm always ports, the environment usually does not.**

---

## 5. Memory and performance notes

The loop rules (throttled posts, macrotask yields, transferred buffers) are in
[`modules/rl.md`](../modules/rl.md#the-loop-and-its-worker). Also:

- **Keep the environment and the learner in one worker.** The loop runs as fast as the dial allows, and
  the canvas repaints at most every 16 ms.
- **Seed everything, and expose the seed.** A comparison with no fixed seed is not a comparison.
- **Terminate the worker on unmount.** That is the whole cleanup. Nothing is persisted or posted.

---

## 6. Reference

- [`/graph`](../../frontend/src/routes/graph.tsx) and its trio: the streaming-training precedent.
- [`webgpu/linearModel.ts`](../../frontend/src/webgpu/linearModel.ts): `cpuMatmul` and the softmax.
- Gymnasium's [`frozen_lake.py`](https://github.com/Farama-Foundation/Gymnasium/blob/main/gymnasium/envs/toy_text/frozen_lake.py),
  the source `gridWorld.ts` transcribes.
- Page construction: [`adding-a-task-page.md`](../guides/adding-a-task-page.md).
