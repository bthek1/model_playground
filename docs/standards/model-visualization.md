# AI Model Visualization Standards

How Model Playground shows **AI models and their internal structure**. The [WebGPU inference
explanation](../explanations/webgpu-inference.md) covers *how* a model runs.

Every model uses one grammar of stages, arrows, heatmaps, chips and charts. A user should see at a
glance **what a model is, how it is built, what its parameters look like and how it performs.**

The reference implementation is the **Training route**, a full-bleed schematic whose background *is*
the model ([`ModelArchitecture.tsx`](../../frontend/src/components/training/ModelArchitecture.tsx),
[`ModelWeights.tsx`](../../frontend/src/components/training/ModelWeights.tsx)). When in doubt, match
it.

---

## 1. Principles

1. **Show real data, never a stock diagram.** Size and label a layer from the actual
   `ModelCard.config`. Draw a weight tile from the live `Float32Array`. Prefer a truthful, ugly
   number to a pretty fake one.
2. **Progressive disclosure.** Lead with the shape (input → op → output). Put parameter budgets,
   tensor shapes and hyperparameters one level in (chips, popovers, dialogs). Put raw dumps behind
   an explicit expand.
3. **Theme-aware by construction.** Use the CSS theme tokens (`--card`, `--muted-foreground`,
   `--chart-1…5`), not a hex that works on one background. Where raw canvas colours are unavoidable
   (signed-weight heatmaps), scale **alpha with magnitude** so near-zero values fade into the card
   in both themes.
4. **Degrade gracefully.** WebGPU may be `unsupported` / `no-adapter` / `no-device`. A view must
   still render *structure* and *metadata* with no GPU. Only the live parts depend on a device.
5. **Honest numbers.** If a value is estimated, or a kernel is unverified against its CPU reference,
   say so.

---

## 2. What to visualize — the anatomy of a model

A view is composed from up to five layers. Render the ones that apply, in this order.

| Layer | What it answers | Source of truth | Typical rendering |
|-------|-----------------|-----------------|-------------------|
| **Identity** | *What is this?* name, task, license, size, public/private | `ModelCard` (`name`, `task`, `license`, `size_bytes`, `is_public`) | Card header + badges; `titleCase(task)`, `formatBytes(size_bytes)` |
| **Structure** | *How is it built?* layers, ops, dataflow, I/O shapes | `ModelCard.config` (tensor shapes, entry points, workgroup sizes) + WGSL kernels | Left-to-right **stage/arrow schematic** (§3) |
| **Parameters** | *What did it learn?* weights & biases per layer | live `Float32Array` weight stream (training) / decoded weights (`weights_url`) | **Heatmap tiles** + diverging legend (§3, §4) |
| **Runtime** | *What is it doing now?* inputs, activations, outputs, tokens | worker inference results | Input preview, activation maps, output probabilities/logits |
| **Performance** | *How well does it run?* latency, throughput, loss/accuracy | `InferenceRun.metrics`, training history | **Charts** (§5): loss/accuracy curves, latency, GFLOP/s |

**Per-task emphasis** (from [`model-task-categories.md`](../model-task-categories.md)):

- **`custom` / tensor ops**: *structure*. The dataflow, tensor shapes, workgroup grid (Tensor route,
  `tensorops.ts`).
- **`vision`**: *runtime*. Input image, class templates or feature/attention maps, class
  probabilities.
- **`llm`**: *runtime + structure*. Token boundaries and ids, per-token output distribution, layer
  stack. Stream tokens and never block the UI.
- **`embedding` / `audio`**: *outputs*. Vector heatmap or similarity, spectrogram.

---

## 3. The visual vocabulary (building blocks)

**Compose these. Do not invent parallel ones.** They live in
[`components/viz/`](../../frontend/src/components/viz/): `schematic.tsx` (Stage / Arrow /
ParamChip), `heatmap.tsx` (HeatmapTile / DivergingLegend), `readout.tsx` (Fact / Score, the
`<dt>`/`<dd>` cells of a metrics readout) and `PanZoom.tsx` (§6). The Training and Tensor routes
compose them.

### Stage
A labelled box for one phase (INPUT LAYER, WEIGHTS + BIAS, OUTPUT). Title
`text-[11px] font-semibold tracking-wide`, sub-label `text-[10px] text-muted-foreground`, container
`rounded-lg border bg-card/60 p-2.5`. See `viz/schematic.tsx::Stage`.

### Arrow
The connector, carrying the operation label (`W·x + b`, `softmax`). Its `⟶` glyph **points down when
stages stack vertically** (`rotate-90 … xl:rotate-0`). See `viz/schematic.tsx::Arrow`.

### ParamChip
A `label value` pill for one scalar fact. Mono `text-[11px]`. Use the `accent` variant
(`bg-primary/15 text-primary`) for the headline number. See `viz/schematic.tsx::ParamChip`.

### Heatmap tile
A `<canvas>` (not `<img>`, not a div grid) drawn per pixel from a `Float32Array`, sized with a
Tailwind `size-*` class or inline `width`/`height`, with `[image-rendering:pixelated]`. One tile per
class, channel or head. `viz/heatmap.tsx::HeatmapTile` takes a strided `at` accessor, so a class
column draws from a larger buffer without a copy (see `ModelWeights.tsx::ClassTemplate`).

### Legend
Every heatmap needs one: numeric end-labels (`−maxAbs … +maxAbs`), a gradient swatch, a plain-words
gloss (`blue = against · red = for`) and optional state (`after epoch 4`). See
`viz/heatmap.tsx::DivergingLegend`.

### Stat tile / KPI
One metric with label, value and optional delta. The value is `tabular-nums` mono, so digits do not
jitter.

### Time-aligned track
A full-width `<canvas>` drawn from a `Float32Array` against **time**: a waveform, a live mic tap, a
per-frame score. `Waveform` / `LiveWaveform` (`audio/Waveform.tsx`) and `VadTimeline`
(`audio/VadTimeline.tsx`) live in [`components/audio/`](../../frontend/src/components/audio/).
Compose these, or add a new track there.

- **Paint in the canvas's own resolved `color`** (`getComputedStyle(canvas).color`), so a Tailwind
  text class themes it.
- **Stacked tracks must share one x-axis.** `/vad` draws both in one `space-y-1` column at the same
  width with the same sample count, so a peak and its score line up. A silently different axis is
  worse than no track.
- **Redraw on resize** (`ResizeObserver`), and degrade when `getContext` returns null, as it does
  under happy-dom.
- **Give it `role="img"` and an `aria-label` that states the data**: "Speech probability for 343
  frames, threshold 0.50". Route tests query by it.

---

### Overlays on a source image (vision)

Boxes, class masks and single-channel maps drawn over a photo live in
[`vision/draw.ts`](../../frontend/src/vision/draw.ts).

- **A sequential map is not a diverging one.** Depth has no meaningful zero, so `drawHeatmap` uses a
  ramp monotonic in lightness, not `paintDiverging`.
- **Normalise per map before painting.** Relative depth has an arbitrary scale. Without this the
  canvas is uniformly black or white.
- **A label's colour is deterministic** (`colorForLabel`), so a class keeps its colour between live
  frames.
- **Composite masks through a scratch canvas**, then `drawImage`. `putImageData` *replaces* pixels
  including alpha, so it erases the picture underneath.
- **Opacity expresses doubt.** A pose heatmap always has a maximum, so an occluded ankle comes back
  as a confident *guess*. `pose/skeleton.ts` fades a joint below its confidence floor and draws each
  limb at the **lower** of its two joints' confidences. Never fade to nothing: a vanished joint
  looks like one the model never returned.
- **Domain drawing that carries a domain contract lives with the domain.** `pose/skeleton.ts` owns
  the skeleton, because it needs the 17-keypoint order. `post_process_pose_estimation` returns
  `labels: number[]` and nothing names them.

**The coordinate space is part of the drawing, and getting it wrong is silent.** The canvas has the
*source* size but the model ran on a downscaled frame. `scaleDetections` maps boxes. `scalePeople`
maps a skeleton and its box together. In reverse, `OverlayCanvas`'s `onPick` converts a click from
CSS pixels to source pixels. A wrong mapping gives a plausible picture, so check the arithmetic in
pure unit tests and the geometry in `@slow` specs.

### Node-link graph (graph ML)

[`GraphCanvas.tsx`](../../frontend/src/components/graph/GraphCanvas.tsx) draws a graph and repaints
it while a model trains.

- **One canvas, not a node per node.** 2708 SVG circles will not animate.
- **Paint the static structure once and blit it.** Edges go to an offscreen canvas keyed on the box
  size, then `drawImage`. A frame costs 2708 arcs, not also 5278 line segments.
- **One `stroke()` for all the edges**, after one `beginPath()`.
- **The coordinate mapping is pure and exported** (`layoutToPixels`). happy-dom gives a canvas no 2D
  context, so a unit test cannot assert a pixel. Split any canvas whose geometry matters this way.

From `/link-prediction`:

- **A prediction drawn over data must look different from the data.** Predicted links are **dashed**
  over solid citations, and the page says so in the header and beside the drawing.
- **A correct but unreadable drawing needs a text form.** Top-ranked pairs sit on top of each other,
  so the line is a few pixels long. Endpoints are ringed and the top pairs are listed. Clicking a
  row rings the pair. `pixelsToNode`, the inverse of `layoutToPixels`, is pure and exported, because
  a mis-mapped click returns a *plausible* node.

**A small graph is SVG.** `/discrete-maths`
([`GraphDiagram.tsx`](../../frontend/src/components/theory/GraphDiagram.tsx)) draws at most 34
nodes, redrawn once per press. SVG gives an element per node, so distance and walk count sit in the
DOM (`data-dist`, `data-walks`, a `<title>`) for a screen reader and a spec. Use a canvas when the
surface *is repainted continuously, or has thousands of marks*. Otherwise draw marks as elements.

- The fit is pure and exported (`graphGeometry.fitToBox`), to the layout's **own extent**. The path
  graph's y values span ±0.08, so the unit square would show a line through an empty box.
- Distance is **sequential** (`reachedOpacity`: near = strong, capped so the number stays legible)
  and always printed on the node. The frontier is ringed *and* dashed.
- The walk-count matrix is sequential on a **log** scale (`countOpacity`), because a row spans 1 to
  thousands. A zero cell is drawn empty, so "no walk of length k" does not read as "few".

### Small multiples (graph ML)

[`ProteinGallery.tsx`](../../frontend/src/components/graph/ProteinGallery.tsx) draws forty-eight
held-out molecules, each outlined by whether the model got it right.

- **Colour what the model answered about, and nothing else.** The class belongs to the *graph*, so
  the border carries it and nodes stay neutral. Coloured dots would imply a per-node answer.
- **Fit each tile to its own extent.** `tilePixels` is pure and exported, and handles a
  **single-node graph**, which the dataset contains and which divides by zero if scaled by its
  extent.
- **Lay out on demand.** All 1113 up front would cost a second. Requests are de-duplicated in
  flight, and a failed one leaves a placeholder.

**A metric shown beside the pictures owes its null model on screen.** See
[`model-page-pattern.md`](model-page-pattern.md) §7.

### Comparison, transparency, and 3-D (vision, Wave 3)

**A result that only means something *against* something else gets a comparison, not a caption.**
[`CompareSlider.tsx`](../../frontend/src/components/vision/CompareSlider.tsx) puts a 2x upscale
under a draggable split against a **baseline the page computes itself** (a bicubic resize).

- **Both halves rasterise at source resolution** and are revealed with `clip-path`. Rasterising at
  display size resamples the evidence, and can make a sharpening model look like a blurring one.
- **Both stay mounted.** Swapping them flickers through a blank frame mid-drag.
- **It is a `slider`, so arrow keys move it.**

**Transparency has to be drawn.** A cut-out on a white card looks like a subject on a white
*background*. `matte.ts`'s `drawCutout` paints a checkerboard first and blends through a scratch
canvas. The **alpha is offered as its own view** (`matteToGrey`), because a cut-out hides a bad
matte. Never threshold it for display: the in-between values are the model's answer.

**A 3-D view is a render pass, and it degrades like one.** `/image-to-3d` is WGSL in
[`webgpu/pointRenderer.ts`](../../frontend/src/webgpu/pointRenderer.ts).

- **Depth testing is not optional.** Without it the back paints over the front and the scene reads
  as fog.
- **WebGPU's `point-list` is always one pixel.** There is no `gl_PointSize`. Draw instanced quads
  and scale the corner offset by `w`, so a point holds its size on screen.
- **Say so when you cannot draw it.** The route falls back to the depth map plus a sentence.

**A control that only changes the *reading* of a result never re-runs the model** (page pattern §7):
the backdrop swap and matte view on `/background-removal`, focal length and point density on
`/image-to-3d`. The camera re-frames on a **new inference**, never on a re-derivation, or dragging a
slider snaps the view back.

---

## 4. Color system

The **OKLCH** theme tokens are in [`frontend/src/index.css`](../../frontend/src/index.css). Reach
for a token before a raw colour.

### Categorical — series, layers, classes
Use `--chart-1 … --chart-5` (`color-chart-1…5`, `var(--chart-N)`), a blue-family ramp. For **more
than five categories**, cycle the ramp with varied lightness or switch to a sequential encoding. Do
not invent hexes. Keep a category's colour stable across the page.

**The one exception: when telling the categories apart *is* the task.** `/graph` paints 2708 dots in
seven classes, so `GraphCanvas.CLASS_COLORS` is a qualitative palette of maximally separated hues.
Such a palette owes fixed values, not theme tokens, so a class does not change identity when the
theme flips, and a legend naming every category.

### Sequential — a single magnitude (activations, attention, similarity, |weight|)
A one-hued ramp from `--muted` (low) to `--primary` (high), or an OKLCH lightness sweep at fixed
hue. Low values recede into the card.

### Diverging — signed values (weights, gradients, logit deltas)
**Red = positive, blue = negative**, with endpoints red-500 `rgb(239,68,68)` and blue-500
`rgb(59,130,246)` and a near-transparent slate midpoint. **Alpha encodes magnitude** (`|t|·255`), so
zero is transparent and one canvas reads in both themes. Normalise by the tensor's largest absolute
value (`maxAbs`), so tiles compare, and show `±maxAbs` in the legend. The shared code is
`viz/heatmap.tsx` (`paintDiverging` + `HeatmapTile` + `DivergingLegend`).

### Status & semantics
`--primary` = active/headline · `--destructive` = error/failed run · `--muted-foreground` =
secondary and inactive. The **status pill** is
`bg-{color}-500/15 text-{color}-700 dark:text-{color}-400`: amber for running/pending, emerald for
done/ready, `destructive` for failed. Bare `text-amber-600` and `text-emerald-600` are under 4.5:1
on white, and `themeContrast.test.ts` refuses them. HUD and overlay surfaces use
`bg-card/60`–`/70 backdrop-blur-md`.

### Rules
- **Never rely on colour alone.** Pair it with a label, shape, position or number.
- **One encoding per channel.** Do not use hue for both class *and* sign in one view.
- **Test both themes** with `ThemeToggle` before shipping.

---

## 5. Charts

Charts cover the **Performance** layer and aggregates over `InferenceRun` metrics.

- **ECharts** for anything interactive, dense or animated. Import it **only** through the lazy
  wrapper [`components/charts/EChart.tsx`](../../frontend/src/components/charts/EChart.tsx) via
  `lazy(() => import("@/components/charts/EChart"))`. The bundle is heavy and must stay out of the
  initial chunk.
- **Inline SVG** for small marks such as a sparkline. Do not add a second charting library.
  [`Sparkline.tsx`](../../frontend/src/components/telemetry/Sparkline.tsx) is the reference:
  `var(--chart-N)` works directly in SVG, with no chart chunk
  ([telemetry-panel.md](../explanations/telemetry-panel.md) §3).
- **Colour series from the theme tokens.** ECharts cannot read CSS vars, so resolve them with
  `getCSSVar()` ([`lib/theme.ts`](../../frontend/src/lib/theme.ts)) keyed on the active theme. Copy
  the `useChartTheme()` hook that `LossChart`/`AccuracyChart` use in `routes/training.tsx`.
- **Never use a bar or line chart to depict *structure*.** That is the schematic (§3). A histogram
  of weight values is fine, because it is data about parameters.
- Label axes with units (`ms`, `tok/s`, `GFLOP/s`, `epoch`) and use `tabular-nums`.

---

## 6. Layout & composition patterns

1. **Card**, the default. A `card.tsx` with header (identity), body (schematic or chart) and footer
   (metrics).
2. **Schematic-as-stage**: the model *is* the page. A full-bleed schematic on a pan/zoom canvas
   ([`viz/PanZoom.tsx`](../../frontend/src/components/viz/PanZoom.tsx): drag to pan, wheel to
   scroll, ⌘/Ctrl-wheel to zoom, double-click to fit), with controls in `dialog`/`popover`/`sheet`
   overlays and charts in a collapsible HUD. This is the Training route.
3. **Split inspect**: schematic on one side, live runtime detail on the other. For interactive
   inference.

`PanZoom` is shared and never inspects its children. `/graph` and `/link-prediction` use it too.
`/graph` paints Cora at a **fixed 720 px square** and pans inside the OUTPUT band, which also
supersamples at rest. Frame the *viewport*, not the content, or a second border pans away.

In every pattern, the `AppLayout` sidebar and navbar stay untouched. Overlays use the shadcn/ui Base
UI primitives (`render` prop, no `asChild`; see [`frontend.md`](frontend.md)). Per-pixel drawing
goes to `<canvas>`, and heavy compute goes to the Web Worker.

---

## 7. Accessibility & performance

**Accessibility**
- Every canvas gets a descriptive `aria-label` (`Weight template for digit 3`).
- Never encode meaning in colour alone (§4).
- Overlays inherit Base UI's focus management. Do not re-implement it.

**Performance**
- Per-pixel imagery → `<canvas>` + `putImageData`, **not** hundreds of DOM nodes. Use a small
  intrinsic size scaled up with CSS.
- **Memoise normalization** (`maxAbs`) with `useMemo` keyed on the tensor.
- **Separate what moves from what does not.** The static layer (edges, an axis, a backdrop) belongs
  in an offscreen canvas keyed on the box size.
- Weight and activation streams arrive through the worker's transferred `ArrayBuffer`s. The training
  worker streams a `WeightSnapshot` (`{ epoch, weights, bias }`, `webgpu/workerClient.ts`) that
  `ModelWeights` renders directly.
- Charts stay lazy-loaded (§5).

---

## 8. Checklist — adding a visualization for a new model

- [ ] **Identity** from the `ModelCard` (name, `titleCase(task)`, `formatBytes(size)`, license,
      visibility).
- [ ] **Structure** as a stage/arrow schematic driven by real `config` shapes, with no GPU required.
- [ ] **Parameters** (if applicable) as canvas heatmap tiles with a diverging legend and `±maxAbs`.
- [ ] **Runtime** (if interactive) from worker results, streamed, off the main thread.
- [ ] **Performance** with the lazy `EChart` wrapper (or inline SVG for a sparkline), series
      coloured from `--chart-*`.
- [ ] Reuse the `Stage` / `Arrow` / `ParamChip` / heatmap / `Legend` primitives.
- [ ] Pass **both themes** and **every WebGPU status**.
- [ ] Give canvases `aria-label`s and pair every colour with a label or number.
- [ ] If the result only means something **against a reference**, draw the reference, computed by
      the page.
- [ ] If a control changes only the **reading** of a result, re-derive. Re-frame a camera only on a
      new *result*.
- [ ] If it needs a GPU, **say so when there is none** and show what you can. `detectWebGPU()`
      returns a status and never throws.

---

## Related

- In-browser inference pipeline:
  [`../explanations/webgpu-inference.md`](../explanations/webgpu-inference.md)
- Adding a model (kernel + registry entry):
  [`../guides/adding-a-model.md`](../guides/adding-a-model.md)
- Model/run API shapes: [`api-contracts.md`](api-contracts.md)
- Task taxonomy: [`../model-task-categories.md`](../model-task-categories.md)
- System architecture: [`../explanations/architecture.md`](../explanations/architecture.md)
