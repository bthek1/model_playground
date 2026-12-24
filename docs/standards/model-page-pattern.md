# Model Page Pattern

Every task page in Model Playground is the same four-stage pipeline:

![SELECT and INPUT are free choices. LOAD and GENERATE are buttons that cost something. OUTPUT shows the result.](../diagrams/page-pipeline.svg)

**Two of those five are buttons, and they are the only two.** SELECT and INPUT are *choices*. They
cost nothing and are reversible. LOAD and GENERATE are *commitments*. LOAD spends bandwidth and the
tab's memory. GENERATE spends GPU and time. Choosing never commits.

Four **bands** render this: SELECT, LOAD, INPUT (also called RUN) and OUTPUT. GENERATE is the
trigger in the INPUT band's transport row. So `ModelPage` has four slots, with testids
`slot-1`…`slot-4`.

This page is the contract. [`model-visualization.md`](model-visualization.md) covers how a model is
drawn. [`adding-a-task-page.md`](../guides/adding-a-task-page.md) is the procedure for a new page.

---

## 1. Principles

1. **The four stages are always visible, in order.** A stage that does not apply renders as
   completed or skipped. §7 lists the pages that drop a band and what they owe for it.
2. **Only the LOAD button loads.** Show the size *before* the download. Never load as a side effect
   of arriving, selecting a model or returning to a page. **A cache hit does not change this**
   (§5b).
3. **One state machine, one vocabulary.** Every task hook exposes the same `status`, `progress`,
   `backend`, `error`, `run`, `running` and `result`.
4. **The worker is the boundary.** LOAD and RUN happen in a Web Worker. The page only sees messages.
   Nothing model-shaped blocks the UI thread.
5. **Degrade, do not disappear.** No WebGPU → WASM. No mic → file upload. A failed load → an error
   in LOAD with a retry, not a blank page.
6. **Only the GENERATE button runs.** Clicking a sample, dropping a file, finishing a recording or
   placing a point on a picture puts an input in the INPUT band and stops. So does editing a prompt,
   a label set, a template or a threshold beside it. Otherwise browsing five samples costs five
   inferences. The corollary: **the input sources are not gated on a loaded model.** Gating them
   forces a download before the user may choose.
7. **Derivation is not running.** A control that only re-reads a result in hand re-derives on the
   main thread without a press: `/vad`'s threshold, detection's confidence floor, segmentation's
   opacity and class toggles. It may act alone because it spends nothing. See §7.

---

## 2. The state machine

Two orthogonal machines run per page. Do not collapse them into one enum.

### Machine A — model lifecycle (`status`, one per worker)

![load() moves idle to loading, then to ready or error. cancel() and a model change return to idle. retry() leaves error.](../diagrams/load-states.svg)

- `idle` is the **default**. The worker is not created until `load()`.
- `cancel()` abandons a download and returns to `idle`. It is not a failure, so no error shows. The
  partial download stays in the browser cache, so a later load resumes from it.
- `retry(overrides?)` merges `overrides` into the `load` message. "Retry on CPU" after a GPU failure
  is `{ backend: "wasm" }`.
- `progress` events are a self-loop on `loading`. They never change `status`.
- Changing the selected model tears the worker down and returns to `idle`.
- `error` means **the model could not be loaded**. A failed *inference* does not leave `ready`.

### Machine B — inference (per request, id-correlated)

![A run gets an id. A partial leaves the count unchanged. A result or an error settles the request. Teardown rejects every pending request.](../diagrams/run-requests.svg)

`running` is `inflight > 0`. Track a **count, not a boolean**. With two overlapping requests, the
first to return clears a boolean while the second is still in flight.

The `id` on an error message is the discriminator. `id != null` is a request failure (Machine B).
`id == null` is a load failure (Machine A).

### `partial` — progress inside one run

A generative decoder answers over seconds, and a VLM (vision-language model) encodes the image
before any token exists. An unlabelled pause looks like a hang. So the worker may report
intermediate state against the request `id`:

```ts
export type ModelResponse<TResult, TPartial = never> =
  | { type: "progress"; progress: ModelProgress }   // Machine A, no id
  | { type: "ready"; model: string; backend: Backend }
  | { type: "partial"; id: number; partial: TPartial }   // Machine B, in-run
  | { type: "result"; id: number; result: TResult }
  | { type: "error"; id?: number; error: string };
```

| It is not | Because |
|---|---|
| a `ModelStatus` | `ready` means the weights are loaded. A run in progress does not move it. There is no fifth state. |
| `progress` | that is Machine A's download and warm-up loop, with no `id`. Sharing it makes "downloading" and "generating" the same event. |
| a running flag | `running` stays an inflight **count**. A partial neither opens nor closes a request. |

`TPartial` defaults to `never`, so the arm is uninhabited for a worker that does not stream.

`useModelWorker` surfaces it as `partial`. It clears when a run starts and when its result or error
lands. A partial whose request **already settled is dropped**, so a late chunk cannot repaint a
finished answer. A page renders `partial ?? result`, never both.

Only the most recent run's partials are kept. `run()` still resolves every overlapping request, but
one field cannot represent two streams. `/image-text-to-text` is the reference caller.

---

## 3. The hook contract

Every task hook returns this shape. Extra task-specific fields are additive. Nothing is renamed.

```ts
export interface ModelTask<TInput, TOutput, TOpts = void, TPartial = never> {
  // --- Machine A: load ---
  status: "idle" | "loading" | "ready" | "error";
  idle: boolean;
  loading: boolean;
  ready: boolean;
  /** The last raw worker progress event. Null outside `loading`. */
  progress: ModelProgress | null;
  /** Aggregate, monotonic progress across every file. Null outside `loading`. */
  loadProgress: LoadProgress | null;
  /** How long the load that produced `ready` took, in ms. */
  loadedInMs: number | null;
  /** Resolved execution backend once `ready`: "webgpu" | "wasm". */
  backend: Backend | null;
  /** Start the download. No-op unless `idle`. */
  load: () => void;
  /** Re-attempt a failed load, same model. No-op unless `error`. */
  retry: (overrides?: Record<string, unknown>) => void;
  /** Abandon a load in flight, returning to `idle`. No-op unless `loading`. */
  cancel: () => void;

  // --- Machine B: run ---
  run: (input: TInput, opts?: TOpts) => Promise<TOutput>;
  /** True while ANY request is in flight (inflight count > 0). */
  running: boolean;
  /** Latest successful output, for pages that display one result at a time. */
  result: TOutput | null;
  /** Latest in-run progress from a streaming worker. Null unless a run is in flight. */
  partial?: TPartial | null;

  /** Load error (status === "error") or the most recent run error. */
  error: string | null;
}
```

Worker creation, teardown, the pending map and the message switch live once, in `useModelWorker`. A
task hook is a thin typed wrapper plus what is genuinely task-specific (ASR's capture loop, TTS's
voice).

**`useEnhance` is the reference implementation.** Older hooks still expose a task-named alias for
`run` (`useTts`'s `synthesize`, `useAsr`'s `transcribe`, `useAudioClassifier`'s `classify`). Do not
add a new alias.

**`cancel()` belongs to Machine A. A long run needs its own exit, `stop()`.** On `/super-resolution`
one *run* is thirty inferences, one per overlapping tile. `useSuperRes` adds `stop()`, which
abandons the remaining tiles and stays `ready`.

- **Keep them distinct.** `cancel()` returns to `idle`. `stop()` leaves the model loaded. One name
  for both makes a Stop button cost a 54 MB re-download.
- **`running` must cover the whole sequence.** The inflight count drops to zero between tiles, so
  the spinner would flicker and re-enable the transport thirty times. `useSuperRes` returns
  `pipe.running || tiles != null`.
- **Report progress in the run's own terms** (`{ done, total }` tiles), derived from the loop. The
  protocol stays one message per inference, so the geometry is unit-testable on the main thread.

---

## 4. The four slots

The page shell composes them and a route supplies content. SELECT and LOAD are used once per
session, so they collapse into a setup rail. RUN and OUTPUT are used on every iteration, so they sit
side by side. A result never lands below the fold, away from the input being edited.

![Setup rail with MODEL and LOAD on the left. Workbench with INPUT, a transport row and OUTPUT on the right.](../diagrams/page-layout.svg)

In band 3, only the **transport row** (the GENERATE trigger, and `/asr`'s Start listening) is gated
on `ready`. The **input surface above it** (samples, upload, drop target, mic, parameters) works in
`idle`.

### 4a. Breakpoints

| Width | Arrangement |
|---|---|
| `< md` (< 768) | One column, all four bands stacked in pipeline order. The page scrolls as one sheet, with no height clamp and no inner scroll containers. |
| `md … xl` | Setup becomes a **horizontal** strip across the top (MODEL beside LOAD). INPUT and OUTPUT are side by side below it. |
| `≥ xl` (1280+) | The full arrangement above: rail, then the two workbench columns. |

**DOM order is pipeline order at every breakpoint.** The CSS grid places children by *area* and
never reorders source, so Tab and a screen reader walk Model → Load → Input → Output.
`ModelPage.test.tsx` asserts it.

Both workbench columns carry `min-h-0 min-w-0`. Without them the inner scroll never engages and a
wide result pushes the page sideways. The height clamp applies only from `md` up, so a short phone
viewport is never trapped in a scroll container.

**Slot rules**

- SELECT is disabled while `loading` or `running`. Switching would discard work the user waits on.
- LOAD is the only slot with a download progress bar. Inference progress belongs in OUTPUT.
- GENERATE is `disabled={!ready || running || <no input held>}`. There is no "queue it up", and no
  other path to an inference.
- The transport row is `sticky bottom-0` inside the input column, so a tall input cannot carry
  GENERATE out of reach. Do not bottom-pin it (`mt-auto`): that opens a chasm when the input is
  short.
- OUTPUT always renders and fills its column. Its empty state describes the coming result, and the
  page does not jump when the result lands.
- Errors render **in the slot that produced them**: a load error in LOAD, a decode error in RUN, an
  inference error in OUTPUT.
- The header's `aside` holds one-line answers, such as a backend chip. It is not a fifth stage.
- Band labels stay generic (Model / Load / Input / Output). `ModelPage` accepts `labels`, but a
  task-named band duplicates the field label below it and makes the accessible name ambiguous. Use
  it only when the task has better words, as `/tensor` does (Operation / Device / Operands).

### 4b. The INPUT band holds the input, and holding it is the point

The input is **state**, not an event. A route keeps the decoded thing (a `RawImage`, a
`Float32Array`, a list of points) and hands the worker a copy or a downscale.

- **Re-running costs no new decode.** Switch checkpoint, press GENERATE, same input. This matters
  most for a 60-second clip or a take the user cannot reproduce.
- **A parameter is a reason to re-run, not to re-capture.** Edit CLAP's prompts, zero-shot's
  template or a VLM's question, press GENERATE, compare.
- **An audio worker detaches the buffer it is given.** `useAudioPick`'s `take()` returns
  `clip.audio.slice()`. Hand over the stored array and the waveform goes blank and the second
  GENERATE has nothing to send. Vision has the same trap in `toPayload`'s `copy` flag.

Use the shared surfaces: [`useImagePick`](../../frontend/src/hooks/useImagePick.ts) with
[`ImageSourcePanel`](../../frontend/src/components/vision/ImageSourcePanel.tsx), and
[`useAudioPick`](../../frontend/src/hooks/useAudioPick.ts) with
[`AudioSourcePanel`](../../frontend/src/components/audio/AudioSourcePanel.tsx). Neither pick hook
takes an `onPicked` callback, on purpose. Thirteen routes once fired an inference from it. Do not
add it back.

**The result belongs to the input that produced it.** A route captures the frame or clip it ran on
(`frame`, `source`, `scored`, `enhanced`) *inside* its run function, and OUTPUT renders that.
Otherwise a new pick redraws the waveform under the previous result, a comparison that was never
computed.

---

### 4c. The wiring is written once

A task route writes the task-specific parts and spreads the rest (#58):

```tsx
const task = useImageClassifier(session.model.id);      // idle by default
const slots = useTaskSlots(session, task, { models: IMAGE_CLASSIFIER_MODELS, busy });

select={<ModelPicker {...slots.picker} />}
load={<ModelStatus {...slots.status} />}
run={<InputPanel … controls={
  <RunButton icon={ImageIcon} running={task.running} runningLabel="Classifying…"
             onRun={classify} disabled={!task.ready || busy || !picked}>
    Classify
  </RunButton>} />}
output={<OutputPanel … error={slots.runError} />}
```

- **[`useTaskSlots`](../../frontend/src/model/useTaskSlots.ts)** returns `picker` and `status`
  props. It splits the §2 error into two **named** fields: `loadError` (already inside `status`) and
  `runError`. It re-probes the cache on `ready`.
- `busy` shuts LOAD and the picker while anything else is in flight. `backend` (from
  `useBackendProbe`) turns on the picker's row gating. The route passes a third error source, such
  as a failed decode, to RUN itself.
- **[`RunButton`](../../frontend/src/components/model/RunButton.tsx)** is the GENERATE trigger. It
  shows a spinner and the present-participle label while running. If `onRun` returns a promise, it
  swallows the rejection, because the hook already reported it in OUTPUT. `disabled` stays the
  route's call. A page with two triggers (`/text-ranking`, `/fill-mask`) uses two.
- **Override after the spread, do not abandon the helper:**
  `<ModelPicker {...slots.picker} onChange={…} />`. The bespoke pages (`/rl`, `/graph`, the tabular
  routes) wire by hand where a helper does not fit.

## 5. Size before load

Before any bytes move, the user sees the estimate:

```
  Whisper base · 74M params · ~140 MB
  ⚠ Large model — slow first load and high memory use.
    Weights are cached after the first download.
```

- A model **already in the browser cache** says so: a `Cached` badge on its row, "already
  downloaded" in place of the size, and "Load model (cached)" on the button. The probe is
  `model/cache.ts`. It reads Cache Storage and answers "not cached" on any failure, because that
  error costs one extra click and the other spends bandwidth unasked.
- `ModelPicker` quotes the estimate **once**. `ModelStatus` does not repeat it.
- Use measured `bytes` per backend when available. Fall back to params × dtype.
- The estimate is **backend-dependent**. A WASM q8 encoder with an fp32 decoder is not the same
  download as fp16 on WebGPU.
- Past `LARGE_MODEL_BYTES` (200 MB), the warning is mandatory.

---

### 5a. Progress while it loads

LOAD reports the **aggregate**, never a raw per-file event. Transformers.js reports 4–8 files
separately, so a raw bar restarts at 0 for each one. `model/progress.ts` folds them into one:

- Percent is **by bytes, across all files with a known size**, and **monotonic**. A newly announced
  file enlarges the denominator and must not drop the bar.
- A file with no announced size is excluded, not guessed. While no size is known the bar is
  **indeterminate** and omits `aria-valuenow`, so assistive tech says "busy".
- **Warm-up is its own phase**: indeterminate and labelled as the first inference.
- **No ETA.** A rate from the first seconds of a multi-file download is wrong by a factor of
  several. Show bytes downloaded and elapsed time.

### 5b. Surviving a refresh

A Worker and its GPU or WASM session cannot outlive a page load. What persists is:

- **the selection** (`store/models.ts`, `localStorage`), validated against the catalogue on read. A
  stored id that no longer ships falls back to the default and is dropped;
- **the weights**, in the browser's cache, which makes the next load cost no bandwidth.

**A refresh restores the decision, never the load.** The page returns on the chosen model, in
`idle`, with "Load model (cached)" on the button. Do not auto-resume on a cache hit, for two
reasons:

- **A cached load is not free.** It takes hundreds of megabytes of memory, a GPU device and seconds
  of warm-up.
- **The user has not asked.** A page that starts working on arrival is a page they do not control.

`store/models.ts` declares `partialize` so a stale `autoResume` key from an older build cannot
revive that behaviour. The cache probe (`session.isCached`) only changes the words on the button.

## 6. Backend selection

Resolved once inside the worker, before `ready`. It never throws and never re-negotiates.

1. If `navigator.gpu` is missing, use **WASM** (q8).
2. If `requestAdapter()` returns null or throws, use **WASM** (q8).
3. Otherwise use **WebGPU** (fp16).

After `ready` the backend is fixed for that worker's life. A later GPU failure is a run error, not a
silent fallback, because switching would make the timings on screen meaningless. A `retry` with
`{ backend: "wasm" }` is the user choosing, not a fallback.

---

## 7. Where the pattern bends

| Page | SELECT | LOAD | RUN | OUTPUT |
|---|---|---|---|---|
| TTS / ASR / Audio Classification | model catalogue | weight download in worker | text / mic / file | audio, transcript, labels |
| Audio to Audio | model catalogue | ONNX graph + constants file | mic / file (48 kHz) | before/after waveforms, A-B play, WAV |
| Voice Activity Detection | catalogue, one entry with **no weights** | ONNX graph, or nothing for the energy baseline | mic / file / sample clip | probability timeline + a draggable threshold |
| Tensor Arithmetic | the operation | GPU probe; WGSL compiles on first use (auto) | operand matrices | heatmap + numeric grid |
| Linear Training | architecture + hyperparams | dataset fetch + kernel compile | train loop | live weights + loss curve |
| Graph ML | the GNN architecture | **a GPU probe and a bundled dataset**, no download | Train / Stop, and a **depth slider that re-trains** | the graph repainted per epoch, accuracy against depth |
| Link Prediction | the GNN architecture | a GPU probe and **the split** (the held-out fraction rebuilds the graph and its layout) | Train / Stop | predicted non-edges dashed over the graph, an AUC, a **top-k slider that only re-draws** |
| Graph Classification | the GNN architecture **and the readout** (sum or mean) | a GPU probe and a 2 MB dataset download, cached after the first visit | Train / Stop | held-out molecules outlined right/wrong, accuracy **never without its baseline** |
| Mask Generation | model catalogue | weight download, **then a per-image encode** | click a point on the picture | the mask, its candidates, its decode time |
| Keypoint Detection | **a pair** of checkpoints | both downloads, one aggregate bar | image / camera, threshold, people cap | skeletons over the frame |
| Video Classification | CLIP catalogue, reused | weight download | a clip, labels, a sample rate | scores over time + a filmstrip |
| Background Removal | model catalogue **+ its licence** | weight download | image / camera frame | cut-out on a checkerboard, backdrop swap, raw matte, PNG |
| Super Resolution | model catalogue | weight download | an image, **plus the tile count and time it will cost** | a draggable split against a bicubic baseline |
| Image to 3D | depth catalogue, reused | weight download **and** a GPU probe | image / camera, focal + density sliders | an orbitable point cloud, or the depth map and why not |
| Tabular Classification | the **model family** and its hyperparameters | **FIT**: no weights, so the band holds the fit and its determinate counter | the CSV, the target, the features, a row to predict | accuracy **against the majority baseline**, confusion matrix, permutation importance, a threshold slider that only re-reads |
| Tabular Regression | the **regression** ladder (ridge, trees, quantile) with its own defaults | **FIT**, as above | the CSV, a numeric target, a **log-transform toggle that spends** | RMSE/MAE/R² against the train-mean baseline **in named units**, predicted-vs-actual, residuals, a quantile band with measured coverage |
| Time Series Forecasting | the baseline and the **season length** | **absent**, and the page says so there | the series, the horizon, the backtest settings | the forecast over a marked held-out region, MASE beside MAE and RMSE, the window spread with the single split drawn across it |
| Reinforcement Learning (`/rl`) | **(environment, algorithm)**: FrozenLake with Q-learning, CartPole with REINFORCE or Actor-Critic. Invalid pairs disabled **with the reason on the row**. Hyperparameters and seed | **absent**: no download and no GPU question | Train / Stop, **Run both** (one seed, in sequence) for CartPole, plus simulation speed and (Q-learning only) a live ε, which steer a run **in progress** | the Q-table as arrows with agreement against value iteration, or the cart and pole, the return curve beside the other algorithm's at the same seed, and the **spread** across seeds |
| Robotics (`/robotics`) | **a pair from two catalogues**: `/zero-shot-object-detection`'s detector and `/depth`'s model | both downloads, **two workers**, one bar from `combineProgress` against the pair's measured sum | phrases, an image or camera frame, a threshold that only re-derives | boxes, the depth map, the **nearest** match, and "grounding, not control" in the description |
| Robotics: behaviour cloning | a **zero-byte entry beside a 357 MB pair** in the same picker, plus demonstration mix, count, obstacle, width and seed | answered at once; the band still renders | the demonstrations, **drawn live**, and Train / Stop | the rollout, the action field, a reached / collided / stalled verdict, **both mixes side by side** at one seed |
| Discrete Maths (`/discrete-maths`) | a small **graph**, six in contrasting pairs (C₈ against C₇, the path against Petersen, plus Zachary's karate club) | **absent**: exact integer arithmetic on ≤ 34 nodes, no worker, no GPU | the source node, and **Step** / Run to end / Reset | the BFS ball with each node's distance, and row *s* of (A + I)ᵏ or Aᵏ with a computed ✓/✗. The A / A + I switch **re-reads** the same k |

### Which band a control belongs in

Ask **what the control invalidates**, not whether it is a slider.

- **It only re-reads the result → OUTPUT, and it never re-runs.** `/vad`'s threshold re-derives
  segments with a pure function
  ([`audio/vad/segments.ts`](../../frontend/src/audio/vad/segments.ts)). If such a knob re-ran, it
  would lag the pointer, flicker `running` and spend battery on a display preference.
- **It changes what the model is asked → RUN, and it re-runs on the next GENERATE.** That covers a
  prompt, a length or a voice. `/pose`'s confidence slider and people cap sit here too: filtering
  afterwards would run the expensive pose pass on people the user excluded. Say so on the page,
  because `/object-detection`'s identical-looking slider only re-derives.
- **It changes the model's shape → RUN, and it re-trains.** `/graph`'s depth slider is one. Its
  predicted/true colour switch, in OUTPUT, re-reads. The page states the difference beside the
  slider.
- **It changes the data → LOAD, and it re-loads.** `/link-prediction`'s held-out fraction makes a
  different split, graph and layout. The page says a move costs a reload.
- **It steers a run in progress → RUN.** `/rl`'s speed dial and live ε change the loop already
  running. They must never *start* one.

### What LOAD can be

- **A fast, free step may auto-run.** A shader compile is one. The band still renders, with
  [`DeviceStatus`](../../frontend/src/components/model/DeviceStatus.tsx) answering "is there a
  GPU?". `autoLoad` exists on `useModelWorker` for this. Never pass it for anything that downloads.
- **Nothing to download is not nothing to do.** `/graph` bundles a 161 KB dataset and trains in the
  tab. LOAD still has to be pressed, because the layout costs about a second. The GPU answer comes
  first, because it picks the compute path.
- **A catalogue entry may cost nothing.** `/vad`'s energy baseline has
  `bytes: { webgpu: 0, wasm: 0 }` and no repo. LOAD resolves at once. Ship a credible no-model
  baseline as an entry where one exists.
- **LOAD may not be the only wait.** `/mask-generation` also has a per-image *encode*. Name it, put
  it in RUN beside the input that caused it, and give it its own testid. A LOAD slot that goes busy
  again says the model is not loaded.
- **A stage may cost two models.** `/pose` is the one exception to "one model live at a time" inside
  one worker. The entry names both checkpoints and quotes their **combined** download, with one
  aggregate bar. `model/progress.ts` keys files on **repo + file**, because both publish an
  `onnx/model_fp16.onnx` and the bar otherwise reaches 100% halfway through.
- **LOAD may be two questions.** `/image-to-3d` downloads weights *and* needs a GPU device to
  render. Give the GPU answer **before** the 50 MB download. With no device the page still shows the
  depth map and says what is missing. An empty canvas would read as "the model failed".
- **Some models cannot run here.** An entry may declare `backends`. `model/useBackendProbe.ts`
  answers before a download, and `ModelPicker` disables the row with the reason. An undecided probe
  (`null`) gates nothing: treating it as WASM greys out every WebGPU model for a frame on each page
  load.

### LOAD as a fit

The tabular routes train the model in the tab, so the route labels slot 2 **Fit**. Machine A stays
`idle → loading → ready | error`. Do not invent a `fitting` status.

- **The fit is a `run`, not the load.** `load` only hands typed arrays to a worker. The fit costs,
  so it is a request, its metrics ride `partial` and `running` stays an inflight count. The FIT
  button posts `load` and its `run` together, and the engine serialises them.
- **A fit's progress is determinate.** Epochs, trees and rows are hyperparameters, so
  `{ done, total }` is known. The counter is route-owned. Do not reuse `model/progress.ts`, which
  counts bytes.
- **The testids stay.** All four bands and their ids are unchanged. `model-ready` fires when a fit
  completes.
- **The two spending buttons are one per band:** FIT in slot 2, PREDICT in the RUN transport.
  Choosing a sample, a file, a target, a feature or a hyperparameter fits nothing. "Pick a target
  column and it fits" is the §1.6 failure with a dropdown.

### Pages with three bands

`/time-series-forecasting`, `/rl` and `/discrete-maths` have no LOAD band. Each says why *where the
band would have been*, because an unexplained gap reads as an oversight. `slot-4` is not rendered
and each route test asserts that. There is no `model-ready`. **No route may drop a band without a
row in the table above and a line here.**

- `/time-series-forecasting`: closed-form baselines over one array. No model, no download, no
  worker, and no GPU question, so `DeviceStatus` would be wrong too.
- `/rl`: it has a worker and a long loop, but Phase 0 of #51 measured that at batch 1 the GPU round
  trip costs more than the arithmetic (`rl/limits.ts`, [`rl.md`](../roadmaps/rl.md) §0). **A band a
  roadmap assigns is a hypothesis. Measure it.**
- `/discrete-maths` (#56): microseconds on the main thread, but **Step** is still a trigger, because
  watching the frontier grow is the lesson. Choosing a graph or a source runs nothing and *clears*
  the result, or a stale ball is drawn over a new source. The A / A + I switch lives in OUTPUT.

### What a page owes the reader

- **Quote a run's cost before it starts** when a run is more than one forward pass.
  `/super-resolution` states the output size, tile count and duration before the press, and offers
  Stop. Check the constant behind an estimate: `MS_PER_TILE` was ten times out until the `@slow`
  spec measured it.
- **Show a metric's null model beside it.** PROTEINS is 663/450, so a model that ignores its input
  scores 59.8 %. `/graph-classification` renders the **majority baseline** beside every accuracy,
  states the margin in points and says when there is none. Other null models: chance, a bicubic
  upscale (`/super-resolution`), an energy threshold (`/vad`). Carry it *with* the metric, or the
  two can come from different data.
- **Put a restrictive licence in SELECT.** `/background-removal` offers one non-commercial model.
  The restriction renders beside the picker, before the download. The permissive model is the
  default.

**Linear Training is the documented exception.** It does not render `ModelPage`. Its full-bleed
pan/zoom canvas *is* the model, with a floating HUD, and its run is a long loop with start/stop. It
still honours the *stages*: the Dataset dialog is LOAD, Tune + Start is RUN, the stats and charts
are OUTPUT, and it shares `DeviceStatus`. A page may earn this exemption. It may not invent a fifth
stage or skip OUTPUT.

There is no placeholder page for an unbuilt task. The sidebar lists only tasks with a route (#59).

---

## 8. Test hooks

These `data-testid`s are a **contract** between Vitest and Playwright. Renaming one breaks two
suites. Add to this table. Do not invent an ad-hoc id. `slot-N` is bound to the step number, not to
a position.

| Test id | Where | Means |
|---|---|---|
| `slot-1` … `slot-4` | `ModelPage` | The bands, in pipeline order. `ModelPage` always renders four. The three-band pages (§7) compose their own shell. |
| `model-size-note` | `ModelPicker` | The selected model's hint, params and per-backend download. |
| `model-size-warning` | `ModelPicker` | The large-model guardrail. Absent below `LARGE_MODEL_BYTES`. |
| `model-ready` | `ModelStatus` | The model loaded. Carries the resolved backend and the load time. |
| `load-progress` | `ModelStatus` | A load in flight. `data-phase` is `connecting` \| `downloading` \| `warmup`. |
| `load-cancel` | `ModelStatus` | Abandon the download. Present only while loading. |
| `model-cached-<id>` | `ModelPicker` | That model's weights are already downloaded. |
| `model-evict` | `ModelPicker` | Clear the selected model's cached weights. |
| `model-unsupported-<id>` | `ModelPicker` | That model needs a backend this machine did not resolve to. |
| `device-ready` | `DeviceStatus` | A GPU device was acquired. |
| `output-panel` | `OutputPanel` | The OUTPUT card, with or without a result. |
| `output-empty` | `OutputPanel` | No result and nothing running. |
| `output-running` | `OutputPanel` | A first run is in flight. Absent when a previous result is still shown. |
| `error-note` | `ErrorNote` | Any error. Also `role="alert"`: prefer the role in assertions. |
| `live-fps` | `ImageSourcePanel` | Measured end-to-end frame rate, while the camera runs. |
| `audio-input` · `audio-input-empty` | `AudioSourcePanel` | The held clip (name, duration, rate, waveform), or no clip yet. |
| `heavy-model-notice` | `/depth` · `/zero-shot-classification` | The extra opt-in for a heavy model. A **size** predicate (`isHeavyDownload` in `model/size.ts`), never a model id. |
| `class-space` | `/segmentation` | What the selected model can possibly say, before the run. |
| `depth-map` · `detection-canvas` · `segmentation-canvas` | vision routes | The rendered overlay, once a result exists. |
| `encode-cost` | `/zero-shot-image-classification` | Per-tower timing, showing when label embeddings were reused. |
| `template-verdict` | `/zero-shot-image-classification` | The top label under each prompt template. |
| `query-groups` | `/zero-shot-object-detection` | Detections by phrase, **including phrases that found nothing**. |
| `neighbours` · `index-size` · `embedding-facts` | `/image-features` | The ranked list, how many pictures are indexed, the vector's norm before/after. |
| `encoding` · `encoded` | `/mask-generation` | The per-image encode, in flight and finished. Distinct from LOAD. |
| `point-canvas` · `points` | `/mask-generation` | The clickable input surface, and the points on it. |
| `mask-canvas` · `mask-facts` · `decode-ms` | `/mask-generation` | The mask, its coverage and IoU, the decode time. |
| `pose-canvas` · `people` · `joints` | `/pose` | Skeletons, one entry per person, per-joint confidence **and position**. |
| `clip-progress` · `filmstrip` · `pooled-winner` · `baseline-note` | `/video-classification` | Sampling and scoring progress, the frames the model saw, the clip-level verdict, the limitation. |
| `pass-count` · `composed-hypothesis` · `template-problem` | `/zero-shot-classification` | The forward passes one press costs, the exact first hypothesis, and the refusal of a template with no `{}`. All derived; none runs anything. |
| `ran-labels` · `ran-template` · `scoring-note` | `/zero-shot-classification` | The label set and template the answer was **actually** produced with, and which normalisation produced the numbers. |
| `span-overlay` · `span-mark` · `span-text` | `SpanOverlay` | The source string with spans marked. Marks slice the **original** characters, so the slices concatenate to the input exactly. A rebuild from tokens lands a character or two off. |
| `span-dropped` · `unplaced-note` | `SpanOverlay` · `/token-classification` | Overlapping spans are **reported, not interleaved**. An entity that could not be placed is said out loud, or it looks like a model that found nothing. |
| `redact-toggle` · `redact-types` · `span-redacted` | `/token-classification` | Redaction and the types it removes. Toggling runs nothing. |
| `answer-span` · `answer-range` · `answer-score` | `/question-answering` | The marked answer, its **character range** (`data-start` / `data-end`), and the score, always shown: 0.04 and 0.98 look identical otherwise. |
| `answer-unaligned` · `no-abstain-note` | `/question-answering` | The fallback when offsets cannot be recovered (quoted, not marked), and the note that this model cannot decline. The note is in OUTPUT's *description*, so it shows before the first result. |
| `mask-token` · `insert-mask` · `mask-note` | `/fill-mask` | The loaded model's own mask token, the button that inserts it, and the note when catalogue and tokenizer disagree. Never write a `[MASK]` literal. |
| `mask-rewritten` · `mask-drift` | `/fill-mask` | A model change rewrote the mask already in the box, and said so. |
| `fill-scores` · `filled` · `probes` | `/fill-mask` | The top-k, the user's sentence with one word spliced in (not the pipeline's decoded `sequence`), the paired bias probes. |
| `ran-text` · `ran-question` | text routes | The input the result was **actually** produced from, captured inside the run. |
| `compare-load` · `compare-cost` | `/text-classification` | The head-to-head's second model: a second download, quoted before the click. |
| `score-near-tie` · `score-single` | `ScoreList` | A near-tie in words, and the refusal to render a lone 1.00 as certainty. |
| `dataset-panel` · `dataset-summary` | tabular routes | Samples, file picker and privacy claim, then the parsed shape. Quotes **both** row counts when the cap bit, and the line of the first skipped row. |
| `column-picker` | tabular routes | Target and features. The target is never offered as a feature, and only the right *kind* of column is offered as a target. |
| `family-compute` · `fit-estimate` | tabular routes | Where the arithmetic runs and why, and the cost of one press on this many rows. Neither runs anything. |
| `fit-button` · `fit-stop` · `fit-progress` | tabular routes | The FIT band's states. `fit-progress` is **determinate** (`phase · done/total`). |
| `metric-block` · `baseline-note` | `/tabular-classification` | The scores with the majority baseline **in the same object**, and the margin in points. |
| `confusion-matrix` · `threshold-control` | `/tabular-classification` | A real `<table>`, and the threshold. It re-derives from held-out probabilities and never refits. |
| `importance-bars` | tabular routes | Permutation importance by **source** column. Negative bars are kept, with the causal caveat beside them. |
| `regression-metrics` · `regression-baseline` · `log-space-metrics` | `/tabular-regression` | Scores with **units named**, the train-mean baseline in those units, and the log-space scores **separately**. Side by side and unlabelled is the mistake the toggle demonstrates. |
| `predicted-vs-actual` · `residual-plot` · `band-coverage` | `/tabular-regression` | The two plots, and the quantile band's **measured** coverage of held-out rows. |
| `coefficients` · `rank-deficient` · `log-toggle` | `/tabular-regression` | Ridge's coefficients on the standardised design, the report of no unique solution, the transform toggle that **spends**. |
| `prediction` · `predict-button` | tabular routes | PREDICT and its result. Typing in the row form runs nothing. |
| `dropped-rows` | tabular routes | Rows dropped because the **target** was blank, with the count. A missing categorical target would read as class 0, a real class. |
| `series-panel` · `series-summary` · `series-gaps` · `series-irregular` | `/time-series-forecasting` | The series and what was found. Gaps and irregular spacing are **reported, never interpolated**: a filled gap puts a seasonal forecast off by a phase. |
| `backtest-controls` · `backtest-strip` · `backtest-spread` | `/time-series-forecasting` | The rolling-origin settings, the per-window chart with the single split across it, the same numbers as text. |
| `metric-table` · `mase-horizon-note` | `/time-series-forecasting` | All four baselines on one window, and the note that **1.0 is break-even only at a horizon of 1**. A naive forecast measures ~1.0 one step out and ~3.0 at fourteen, with nothing wrong. |
| `no-fit-band` · `no-model-note` | `/time-series-forecasting` | Why there is no FIT band, and that the page has no learned model. The note is in OUTPUT's **empty state**. |
| `no-load-band` · `train-button` · `rl-progress` · `rl-empty` | `/rl` | Why there is no LOAD band, the one spending button, the episode / ε line. |
| `grid-canvas` · `policy-grid` · `rl-scoreboard` · `success-rate` · `greedy-rate` · `policy-agreement` · `rl-history` · `return-chart` · `epsilon-lesson` | `/rl` | The Q-table drawn and **as text** (`policy-grid` carries `data-state` / `data-action`, because a canvas cannot be read), the scores with value-iteration agreement, the ε = 0 claim. |
| `algorithm-picker` · `pairing-reason-<algorithm>` · `run-both` · `run-both-note` · `rl-notes` | `/rl` | The pair picker with each invalid pair's **reason on its row**, the head-to-head and its fixed seed, the Decision Transformer / RL-for-LLMs notes (in OUTPUT's description until a result exists, below it after). |
| `cartpole-canvas` · `pg-scoreboard` · `pg-mean-return` · `pg-weight` · `seed-spread` · `spread-reinforce` · `spread-actor-critic` · `pg-history` · `normalise-note` | `/rl` (CartPole) | The cart and pole, the mean return, the **weight on ∇log π** (\|G\| or \|A\|), the spread across seeds. The claim is a spread, never a per-seed winner. |
| `no-load-band` · `graph-facts` · `step-count` · `graph-diagram` · `node-<v>` · `bfs-stats` · `stat-ball` · `stat-frontier` · `stat-walks` · `stat-ecc` · `bfs-done` · `walk-matrix` · `walk-support` · `verdict` | `/discrete-maths` | The drawing **as data**: `node-<v>` carries `data-reached`, `data-dist` and `data-walks`. `walk-support` lists the row's nonzero nodes (`data-count`). `verdict` carries `data-match`, **computed**, never narrated. |
| `demo-preview` · `demo-summary` · `cloning-result` · `cloning-verdict` · `cloning-pair` · `verdict-both` · `verdict-one` · `cloning-fix` | `/robotics` (behaviour cloning) | The demonstrations, the rollout and action field with a `data-outcome` of `reached` / `collided` / `stalled`, **both mixes side by side**, and the fix the page names but does not demonstrate (action chunking, diffusion policies). |

**Layout is a Playwright assertion, never a Vitest one.** happy-dom has no geometry, so a route test
asserts presence and order only. `e2e/specs/model-page.spec.ts` asserts, at 1440×900, that INPUT and
OUTPUT are horizontally disjoint and vertically aligned, that OUTPUT starts above the fold and that
the document never scrolls horizontally. At 375×812 it asserts that the bands stack in increasing
`y`.

Prefer role and text queries. A band is a labelled `region`, so `getByLabelText(/text/i)` matches
both a band named "Text" and a field inside it.

### The shared harness

[`src/test/taskPage.tsx`](../../frontend/src/test/taskPage.tsx) (#58) provides:

- `idleTask` / `readyTask` / `loadingTask` / `loadErrorTask`: a mocked hook result from a route's
  base.
- `routeComponent(await import("@/routes/x"))`: the page off the real `createFileRoute`, so no
  router mock.
- `describeTaskPageContract({ render, hook, base, setState, trigger })`: call it inside the route's
  own `describe`. It registers six checks: no load on arrival, LOAD fires `load()` from slot 2, four
  slots with `output-empty`, GENERATE shut until `ready`, a load error in LOAD, a run error in
  OUTPUT with the model still loaded. `taskPage.test.tsx` runs it against a deliberately broken
  page.

**[`conventions.test.ts`](../../frontend/src/__tests__/conventions.test.ts) reads the source and
fails, naming the file**, when:

- a route that calls `useModelSelection` skips `useTaskSlots`, or its test skips
  `describeTaskPageContract`;
- a route hand-writes the error split, calls `useCacheRefresh`, or builds a spinner trigger instead
  of a `RunButton`;
- a hook hand-writes the catalogue lookup.

A copy of an old pattern renders fine and passes its own tests, so only a source check catches it.
[`token-classification.test.tsx`](../../frontend/src/__tests__/routes/token-classification.test.tsx)
is the reference. The contract suite is **additive**: checks on how *this* page takes its input stay
in the route's own file.

### What every task page's tests cover

- Nothing downloads on mount: the hook was called with **no `autoLoad` argument at all**, *and*
  `load` was not called.
- `load()` fires from the LOAD slot, `retry()` from its error state, `cancel()` from the progress
  row.
- After a refresh the stored selection is restored and the page is `idle`, **including when the
  weights are cached**. Seed a stale `autoResume` key in `localStorage` and assert it changes
  nothing.
- **Choosing an input runs nothing.** Pick a sample while `ready`. Assert `run` was *not* called and
  `output-empty` is still visible. Then press GENERATE and assert it was. This is the most valuable
  assertion, because an input that silently runs looks like a working page.
- **The input survives its run.** Press GENERATE twice, or change a parameter between. Assert one
  `fetch`, `decodeToMono` or `recordMic` against two `run` calls.
- The input *sources* work in `idle`. Only GENERATE is gated on `ready`.
- All four slots render, with `output-empty`, before any run.
- A load error renders in LOAD, a run error in OUTPUT, and the page stays usable.
- A control the page says re-derives **does not** call `run`. One it says re-runs **does**.
- Where a route declares `backends`, an unsupported model is listed but not selectable, and an
  undecided probe gates nothing.

**A page that fits instead of downloading** owes the same list, with these changes:

- **Nothing fits on mount**: no `autoLoad` argument, and neither `load` nor `fit` called.
- **Choosing a dataset, a target, a feature or a hyperparameter fits nothing.**
- There is no cached-weights case. Instead **assert that nothing is persisted or uploaded**: spy on
  `fetch`, `indexedDB.open` and `Storage.setItem` across a real fit.
- **Assert the hyperparameter defaults are swapped with the family**, not inherited.

**A page with no worker owes an assertion that it still has none**, because a refactor can undo it
with nothing visible. Stub `globalThis.Worker` in the unit test (happy-dom ships none, so the stub
makes the assertion reachable) and count constructions in the E2E spec.

**Where a component's decision lives in a chart option**, assert the option object. Mock the lazy
`EChart` wrapper, capture its props, and check series order, colour by sign, or that a forecast
covers only the held-out region. Mock `getCSSVar` to echo its token name, or every colour resolves
to `""`.

## 9. Checklist — adding a task page

The contract half. The full procedure, with taxonomy, copy and share card, is in
[`adding-a-task-page.md`](../guides/adding-a-task-page.md).

- [ ] Catalogue entry: `id`, `label`, `hint`, `params`, measured `bytes` per backend, plus `graphs`
      where the repo has no `model.onnx`, and `backends` where a backend genuinely cannot run it
- [ ] Worker on the shared protocol (`load` / `run` messages, id-correlated)
- [ ] Hook wraps `useModelWorker` and returns the §3 contract verbatim
- [ ] Page uses `ModelPage` + the four slots, with no grid of its own
- [ ] The input surface fills its column (`flex-1`) if it is the column's main element
- [ ] Nothing downloads until LOAD is pressed: not on arrival, a model change or a cached refresh
- [ ] Selection persisted through `useModelSelection`, with the route's own `routeKey`
- [ ] Size estimate + large-model warning shown before load
- [ ] The input is **held** (`useImagePick` / `useAudioPick` or state), and choosing one runs
      nothing
- [ ] Exactly one GENERATE trigger, gated on `ready` + an input. The sources above it are not gated
- [ ] A parameter beside the input re-runs on the next GENERATE, never on the keystroke
- [ ] OUTPUT has an empty state, a running state and an error state
- [ ] Errors land in the slot that produced them
- [ ] SELECT/LOAD wired through `useTaskSlots`, and GENERATE is a `RunButton` (§4c)
- [ ] Unit tests for the hook, and a route test that calls `describeTaskPageContract` and adds the
      input-specific half of §8's list
- [ ] Task row added and mapped in `REAL_ROUTES`. A row without a route throws
- [ ] Added to `e2e/specs/model-page.spec.ts`'s route table and to `model-ids.spec.ts`
- [ ] A `@slow` spec that asserts a **property**, never a count

---

## Related

- [`model-visualization.md`](model-visualization.md): how a model and its internals are drawn
- [`../explanations/webgpu-inference.md`](../explanations/webgpu-inference.md): how inference runs
- [`../guides/adding-a-model.md`](../guides/adding-a-model.md): kernels, checkpoints and engines

## Reference implementations

| Piece | File |
|---|---|
| State machines | [`frontend/src/model/useModelWorker.ts`](../../frontend/src/model/useModelWorker.ts) |
| Contract types | [`frontend/src/model/types.ts`](../../frontend/src/model/types.ts) |
| Shell + slots | [`frontend/src/components/model/`](../../frontend/src/components/model/) |
| The smallest complete page | [`routes/image-classification.tsx`](../../frontend/src/routes/image-classification.tsx). Read this one first. A picture can be picked before a model loads |
| A weight-downloading page | [`routes/text-to-speech.tsx`](../../frontend/src/routes/text-to-speech.tsx) |
| A compile-only page | [`routes/tensor.tsx`](../../frontend/src/routes/tensor.tsx) |
| OUTPUT has a knob | [`routes/vad.tsx`](../../frontend/src/routes/vad.tsx): the threshold re-derives, never re-runs |
| A second, named wait | [`routes/mask-generation.tsx`](../../frontend/src/routes/mask-generation.tsx): LOAD is the download, `encoding` is the per-image pass |
| Two models | [`routes/pose.tsx`](../../frontend/src/routes/pose.tsx): one combined size, one bar, controls that re-run on purpose |
| Framing is a requirement | [`routes/video-classification.tsx`](../../frontend/src/routes/video-classification.tsx): a frame-level baseline, stated in copy an E2E spec asserts |
| The answer streams | [`routes/image-text-to-text.tsx`](../../frontend/src/routes/image-text-to-text.tsx): `partial` carries the encode stage and the tokens |
| The contract, asserted | [`frontend/e2e/specs/model-page.spec.ts`](../../frontend/e2e/specs/model-page.spec.ts) |
