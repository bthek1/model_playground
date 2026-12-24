# AI Model Visualization Standards

How Model Playground presents **AI models and their internal structure** to the user.
This is the visual counterpart to the [WebGPU inference explanation](../explanations/webgpu-inference.md):
that document covers *how* a model runs; this one covers *how we show it*.

The goal is a single, coherent visual language so that every model — a 7,850-parameter
linear classifier today, a quantized transformer tomorrow — is rendered with the same
grammar of stages, arrows, heatmaps, chips, and charts. A user should be able to look at
any model page and understand, at a glance: **what it is, how it's built, what its
parameters look like, and how it performs.**

The reference implementation of everything here is the **Training route** — a full-bleed
schematic whose background *is* the model
([`components/training/ModelArchitecture.tsx`](../../frontend/src/components/training/ModelArchitecture.tsx),
[`ModelWeights.tsx`](../../frontend/src/components/training/ModelWeights.tsx)). When in doubt,
match those components.

---

## 1. Principles

1. **Show real data, never a stock diagram.** A layer block should be sized/labelled from
   the actual `ModelCard.config`; a weight tile must be drawn from the live `Float32Array`,
   not a placeholder image. The linear classifier's weight templates *sharpen into digit
   shapes as training runs* precisely because they read the real weight stream. Prefer a
   truthful, ugly number to a pretty fake one.
2. **Progressive disclosure.** Lead with the shape (input → op → output). Put parameter
   budgets, tensor shapes, and hyperparameters one level in (chips, popovers, dialogs).
   Put raw dumps (full weight matrices, per-token logits) behind an explicit expand.
3. **Theme-aware by construction.** Everything must read correctly in light *and* dark.
   Use the CSS theme tokens (`--card`, `--muted-foreground`, `--chart-1…5`) — never
   hard-code a hex that only works on one background. Where raw canvas colors are
   unavoidable (signed-weight heatmaps), scale **alpha with magnitude** so near-zero
   values fade into the card and the encoding survives both themes.
4. **Degrade gracefully.** WebGPU may be `unsupported` / `no-adapter` / `no-device`
   (see [webgpu-inference.md](../explanations/webgpu-inference.md)). A model view must still
   render its *structure* and *metadata* with no GPU — only the live/animated parts
   (running inference, updating weights) depend on a device.
5. **Cross-checked and honest.** Numbers shown to the user (GFLOP/s, latency, tokens/sec)
   are the same ones we `POST` to `/api/registry/runs/`. If a value is estimated or a
   kernel is unverified against its CPU reference, say so — don't imply precision we
   don't have.

---

## 2. What to visualize — the anatomy of a model

Every model view is composed from up to five layers of detail. Not every model has all
five; render the ones that apply, in this order of prominence.

| Layer | What it answers | Source of truth | Typical rendering |
|-------|-----------------|-----------------|-------------------|
| **Identity** | *What is this?* name, task, license, size, public/private | `ModelCard` (`name`, `task`, `license`, `size_bytes`, `is_public`) | Card header + badges; `titleCase(task)`, `formatBytes(size_bytes)` |
| **Structure** | *How is it built?* layers, ops, dataflow, I/O shapes | `ModelCard.config` (tensor shapes, entry points, workgroup sizes) + WGSL kernels | Left-to-right **stage/arrow schematic** (§4) |
| **Parameters** | *What did it learn?* weights & biases per layer | live `Float32Array` weight stream (training) / decoded weights (`weights_url`) | **Heatmap tiles** + diverging legend (§5) |
| **Runtime** | *What is it doing now?* inputs, activations, outputs, tokens | worker inference results | Input preview, activation maps, output probabilities/logits |
| **Performance** | *How well does it run?* latency, throughput, loss/accuracy | `InferenceRun.metrics`, training history | **Charts** (§6): loss/accuracy curves, latency, GFLOP/s |

**Per-task emphasis** (from [`model-task-categories.md`](../model-task-categories.md)):

- **`custom` / tensor ops** — emphasise *structure*: the matmul/elementwise dataflow, tensor
  shapes, workgroup grid. (See the Tensor route + `tensorops.ts`.)
- **`vision`** — emphasise *runtime*: input image, per-class weight templates or feature/attention
  maps, output class probabilities. (See MNIST training.)
- **`llm`** — emphasise *runtime + structure*: tokenizer view (token boundaries + ids),
  per-token output distribution, KV-cache/layer stack. Stream tokens; never block the UI.
- **`embedding` / `audio`** — emphasise *outputs*: vector heatmap / similarity, spectrogram.

---

## 3. The visual vocabulary (building blocks)

These are the reusable primitives. New model views should **compose these**, not invent
parallel ones. The canonical implementations live in
[`components/viz/`](../../frontend/src/components/viz/) — `schematic.tsx` (Stage / Arrow /
ParamChip), `heatmap.tsx` (HeatmapTile / DivergingLegend) and `readout.tsx` (Fact / Score,
the `<dt>`/`<dd>` cells of a metrics readout — the three graph pages use them). Both the
Training route (`components/training/`) and the Tensor route (`routes/tensor.tsx`) compose
them.

### Stage
A labelled box for one phase of the pipeline (INPUT LAYER, WEIGHTS + BIAS, OUTPUT). Title
in `text-[11px] font-semibold tracking-wide`, sub-label in `text-[10px] text-muted-foreground`,
container `rounded-lg border bg-card/60 p-2.5`. See `viz/schematic.tsx::Stage`.

### Arrow
The connector between stages, carrying the operation label (`W·x + b`, `softmax`). Mono
label, big `⟶` glyph that **rotates to point down when stages stack vertically**
(`rotate-90 … xl:rotate-0`) so the schematic reflows on narrow screens. See
`viz/schematic.tsx::Arrow`.

### ParamChip
A compact `label value` pill for a single scalar fact — parameter counts, tensor dims,
hyperparameters. Mono `text-[11px]`; use the `accent` variant (`bg-primary/15 text-primary`)
for the headline number (e.g. total params). See `viz/schematic.tsx::ParamChip`.

### Heatmap tile
A `<canvas>` (not `<img>`, not a div grid) drawn per-pixel from a `Float32Array`, sized with
a Tailwind `size-*` class (or inline `width`/`height` to preserve aspect ratio) and
`[image-rendering:pixelated]` so individual weights/activations stay crisp when scaled up. One
tile per class/channel/head. `viz/heatmap.tsx::HeatmapTile` accepts a strided `at` accessor so
a class column can be drawn out of a larger buffer without copying it (see
`ModelWeights.tsx::ClassTemplate`).

### Legend
Every heatmap needs one: the value→color mapping made explicit, with numeric end-labels
(`−maxAbs … +maxAbs`), a gradient swatch, a plain-words gloss (`blue = against · red = for`),
and optional state (`after epoch 4`). Never ship a colored visualization without its legend.
See `viz/heatmap.tsx::DivergingLegend`.

### Stat tile / KPI
A single metric with label + value (+ optional delta). Value in `tabular-nums` mono so digits
don't jitter as they update. Used for latency, throughput, param counts, accuracy.

### Time-aligned track
A full-width `<canvas>` drawn from a `Float32Array` against a **time** x-axis, for signals the
user reads left-to-right: the waveform of a clip, a live mic tap, a per-frame model score. These
live in [`components/audio/`](../../frontend/src/components/audio/) rather than `viz/` because
they are audio-domain, but they share one grammar and it is the grammar that matters:

- **Paint in the canvas's own resolved `color`** (`getComputedStyle(canvas).color`), never a
  hard-coded fill, so a Tailwind text class themes them in both schemes. Same rule as the
  heatmap's alpha-encoded magnitude, reached a different way.
- **Stacked tracks must share one x-axis.** `/vad` draws `Waveform` and `VadTimeline` in a
  single `space-y-1` column at the same width, with the same number of samples behind them, so
  a peak and its speech score line up vertically. A track whose axis silently differs from the
  one above it is worse than no track.
- **Redraw on resize** (`ResizeObserver`) and degrade when the 2-D context is missing — every
  one of these renders under happy-dom in the unit tests, where `getContext` returns null.
- **Give it `role="img"` and an `aria-label` that states the data**, not the picture:
  "Speech probability for 343 frames, threshold 0.50". It is also what the route tests query by.

`Waveform` / `LiveWaveform` (`audio/Waveform.tsx`) and `VadTimeline` (`audio/VadTimeline.tsx`)
are the implementations. A new time-series track composes these, or joins them here.

---

### Overlays on a source image (vision)

Boxes, class masks and single-channel maps drawn *over* a photo live in
[`vision/draw.ts`](../../frontend/src/vision/draw.ts), for the same reason the
audio timeline components live in `components/audio/`: they are domain-specific,
but they share this grammar. Three rules carry over, and one is new:

- **A sequential map is not a diverging one.** Depth has no meaningful zero, so
  `drawHeatmap` uses a ramp that is monotonic in lightness rather than the
  red/blue `paintDiverging` above. Signed tensors still use `viz/heatmap.tsx`.
- **Normalise per map before painting.** Relative depth arrives on an arbitrary
  scale; without rescaling to the values present the canvas is uniformly black or
  uniformly white, and the page reads as broken rather than wrong.
- **A label's colour is deterministic** (`colorForLabel`), so a class keeps its
  colour between frames of a live feed. A class that changes colour every frame is
  worse than no colour at all.
- **Composite masks through a scratch canvas**, then `drawImage`. `putImageData`
  *replaces* pixels including alpha, so writing an overlay straight onto the
  target erases the picture underneath instead of tinting it.
- **Opacity is how an overlay expresses doubt.** A pose heatmap always has a maximum
  somewhere, so an occluded ankle comes back as a confident-looking *guess*, not as an
  absence. `pose/skeleton.ts` fades a joint below its confidence floor rather than
  hiding it — and draws each limb at the **lower** of its two joints' confidences,
  because an edge is only as believable as its weakest end and averaging would let one
  solid joint carry a guessed one into looking certain. Never fade to nothing: "the
  model put it here and does not believe it" is information, and a joint that vanishes
  is indistinguishable from one the model never returned.
- **A skeleton is not a generic overlay**, which is why `pose/skeleton.ts` owns it rather
  than `draw.ts`. The three forms in `draw.ts` are meaningful for any task; a skeleton is
  meaningless without its specific 17-keypoint ordering, and the index *is* the label —
  `post_process_pose_estimation` returns `labels: number[]` and nothing else names them.
  Domain drawing that carries a domain contract lives with the domain.

### Node-link graph (graph ML)

A graph drawn as dots and lines, repainted while a model trains over it —
[`components/graph/GraphCanvas.tsx`](../../frontend/src/components/graph/GraphCanvas.tsx),
the Graph ML route's whole OUTPUT slot. Four rules, and the last two are
performance constraints that change the design rather than merely tune it:

- **One canvas, not a node per node.** 2708 SVG circles will not animate, and
  this surface is repainted every epoch. The same rule as the per-pixel imagery
  in §7, arrived at from the other direction.
- **Paint the static structure once and blit it.** Edges never move during
  training; only the colours change. They are drawn into an offscreen canvas
  keyed on the box size and `drawImage`d underneath each repaint, so a frame
  costs 2708 arcs rather than 2708 arcs plus 5278 line segments.
- **One `stroke()` for all the edges**, after one `beginPath()`. A stroke per
  edge is the difference between a frame and a slideshow.
- **The coordinate mapping is pure and exported**, because happy-dom gives a
  canvas no 2D context and a unit test therefore cannot assert a single pixel.
  `layoutToPixels` is where an off-centre drawing or a stretched aspect ratio
  gets caught; what the canvas actually paints is asserted in a real browser by
  the route's E2E spec. Any canvas whose geometry is worth getting right should
  split the same way.

Two extensions, both from `/link-prediction`, and both general:

- **A prediction drawn over data must look different from the data.** Predicted
  links are **dashed** over the solid citations, and the page says so twice — the
  header and beside the drawing. A dashed line across a gap is a claim; a solid
  one reads as a fact.
- **A drawing can be correct and unreadable, and then it needs a text form.** The
  pairs a link predictor ranks highest already share neighbours, so the layout has
  put them on top of each other and the line between them is a few pixels long —
  drawn, and unfindable among 2708 dots. Endpoints are ringed, and the top pairs
  are listed as text; clicking a row rings the pair on the canvas. The list turned
  out to carry the page's best evidence (every top pair is same-topic), which the
  drawing never could. `pixelsToNode` — the click's inverse of `layoutToPixels` —
  is pure and exported for the reason §3's SAM note gives: a mis-mapped click
  returns a *plausible* node.

**A small graph is SVG, and the canvas rule does not apply to it.**
`/discrete-maths`
([`components/theory/GraphDiagram.tsx`](../../frontend/src/components/theory/GraphDiagram.tsx))
draws at most 34 nodes, redrawn once per button press rather than every epoch. At that
size SVG costs nothing and buys an element per node: the distance and walk count sit in
the DOM (`data-dist`, `data-walks`, a `<title>`), where a screen reader and a spec can read
them. A canvas would show them only as pixels. The criterion is the one this section already
states, read the other way: *is it repainted continuously, or are there thousands of marks?*
If neither, draw marks as elements. Three details carry over from the canvas:

- The fit is pure and exported (`graphGeometry.fitToBox`), to the layout's **own extent**
  as `ProteinGallery` fits its tiles. The path graph's y values span ±0.08, and fitting the
  unit square instead draws it as a line through an empty box.
- Distance is a **sequential** magnitude (`reachedOpacity`: near = strong, capped so the
  printed number stays legible) and is always also printed on the node. The frontier is
  ringed *and* dashed, not only shaded.
- The walk-count matrix is sequential on a **log** scale (`countOpacity`), because one row
  spans 1 to thousands. A zero cell is drawn empty and nothing else: "no walk of length k"
  is the fact the page is about, and it must not read as "few".

### Small multiples (graph ML)

`/graph-classification` has one label per graph, so the roadmap fairly called it
"a much smaller visual payoff" than a colour per node. The payoff it does have is
**comparison** —
[`components/graph/ProteinGallery.tsx`](../../frontend/src/components/graph/ProteinGallery.tsx)
draws forty-eight held-out molecules as a grid of small canvases, each outlined by
whether the model got it right. Three rules:

- **Colour what the model answered about, and nothing else.** The class belongs to
  the *graph*, so the border carries right-or-wrong and every node is one neutral
  colour. Colouring the dots would imply a per-node answer the model never gave.
- **Fit each tile to its own extent**, not the unit square its layout was
  normalised in, or a four-node chain draws as a dot in one corner. `tilePixels` is
  pure and exported, and writing it that way immediately forced the case that
  matters: a **single-node graph**, which the dataset really contains and which
  divides by zero if scaled by its extent.
- **Lay out on demand.** A tile asks for its own layout; laying out all 1113 up
  front would be a second of work for pictures nobody has asked for. Requests are
  de-duplicated while in flight, and a failed one leaves a placeholder rather than
  failing the page — a tile is a picture, not a result.

And one rule that is not about drawing at all: **a metric shown beside the
pictures owes its null model on screen.** PROTEINS is 663/450, so 60 % accuracy is
what a model that ignores the molecule scores; the gallery page renders that
baseline beside every accuracy and as a line across the chart. See
[`model-page-pattern.md`](model-page-pattern.md).

### Comparison, transparency, and 3-D (vision, Wave 3)

Three surfaces arrived with the carve-out routes, and each answers a question the
overlays above cannot.

**A result that only means something *against* something else gets a comparison,
not a caption.** A 2x upscale on its own proves nothing — every upscaler produces
one, and the eye has no reference. [`components/vision/CompareSlider.tsx`](../../frontend/src/components/vision/CompareSlider.tsx)
puts the model's output under a draggable split against a **baseline the page
computes itself** (a plain bicubic resize of the same input). Three rules:

- **Both halves rasterise at source resolution** and are revealed with
  `clip-path`, never by sizing the canvases to the display. Rasterising at display
  size resamples both, and a comparison that resamples its own evidence can make a
  sharpening model look like a blurring one.
- **Both stay mounted.** Swapping which one is rendered flickers through a blank
  frame mid-drag, exactly when the user is looking hardest.
- **It is a `slider`, so arrow keys move it.** A drag-only comparison is a
  comparison a keyboard user cannot make.

**Transparency has to be drawn, or it is invisible.** A cut-out painted on a white
card is indistinguishable from a subject on a white *background*, so `matte.ts`'s
`drawCutout` paints a checkerboard first and blends the result over it — through a
scratch canvas and `drawImage`, for the `putImageData` reason above. And the
**alpha itself is offered as its own view** (`matteToGrey`): a cut-out hides a bad
matte behind the subject's own colours, and a flat grey matte does not. Never
threshold it for display — the in-between values are the model's actual answer,
and a page that rounds them is showing a segmentation of a matting model.

**A 3-D view is a render pass, and it degrades like one.** `/image-to-3d` is the
only visualization here that is not a 2-D canvas: it is WGSL in
[`webgpu/pointRenderer.ts`](../../frontend/src/webgpu/pointRenderer.ts). Three
things generalise from it:

- **Depth testing is not an optimisation.** Without it the points draw in buffer
  order, the back of the scene paints over the front, and the result reads as fog
  rather than as geometry.
- **Points need a size the API will not give you.** WebGPU's `point-list` is
  always exactly one pixel — there is no `gl_PointSize` — so a few hundred
  thousand points on a high-DPI backing store read as faint noise. Draw instanced
  quads and scale the corner offset by `w` so a point holds its size on screen.
- **Say so when you cannot draw it.** `detectWebGPU()` never throws, so the
  failure is a *status*. The route falls back to the depth map plus a sentence; an
  empty canvas would read as "the model failed" rather than "this machine has no
  GPU".

**And a control that only changes the *reading* of a result must never re-run the
model.** The backdrop swap and matte view on `/background-removal`, and the focal
length and point density on `/image-to-3d`, all re-derive from a result already in
hand. This is the visualization-side statement of the same rule
[`model-page-pattern.md`](model-page-pattern.md) §7 makes about OUTPUT knobs — and
on `/image-to-3d` it has a second consequence: the camera re-frames on a **new
inference**, never on a re-derivation, or dragging a slider snaps the view back to
its default and the visualization fights the user.

**The coordinate space is part of the drawing, and getting it wrong is silent.**
Every overlay here is painted onto a canvas sized to the *source* image while the model
ran on a downscaled frame, so something has to map between them —
`scaleDetections` for boxes, `scalePeople` for a skeleton and its box together (scaling
one without the other shrinks the skeleton away from its own outline). The same applies
in reverse for input: `OverlayCanvas`'s `onPick` converts a click from CSS pixels back to
source pixels, because the canvas is scaled down by CSS and a raw offset is wrong by that
factor. None of these produce an error when wrong — they produce a plausible picture. A
canvas assertion cannot catch it either, so the checks live in pure unit tests over the
arithmetic and in `@slow` specs that assert geometry.

---

## 4. Color system

Model Playground uses **OKLCH** theme tokens defined in
[`frontend/src/index.css`](../../frontend/src/index.css). Reach for a token before a raw color.

### Categorical — series, layers, classes
Use the five chart tokens `--chart-1 … --chart-5` (exposed as `color-chart-1…5` and CSS
`var(--chart-N)`). They form a blue-family ramp tuned for both themes. For **more than five
categories**, don't invent ad-hoc hexes — cycle the ramp with varied lightness, or switch to a
sequential encoding. Keep a category's color stable across every chart on the page.

**The one exception, and its criterion.** When the category *is* the result the user is reading
— not a series in a chart, but the value painted onto every mark of a dense plot — a
blue-family ramp cycled by lightness stops being legible at exactly the moment it matters.
Graph ML's node classification paints 2708 dots in seven classes and the whole point is
watching communities separate, so `GraphCanvas.CLASS_COLORS` is a purpose-built qualitative
palette of maximally separated hues. The criterion is **"is distinguishing the categories the
task?"** — if the answer is no, cycle the ramp. A palette that takes this exception owes the
other two rules in return: fixed values rather than theme tokens, so a class does not change
identity when the theme flips (the same reason `paintDiverging` fixes its endpoints), and a
legend naming every category, because §4's "never encode meaning in colour alone" is not what
is being relaxed here.

### Sequential — a single magnitude (activations, attention, similarity, |weight|)
A one-hued ramp from `--muted` (low) to `--primary` (high), or a perceptually-uniform OKLCH
lightness sweep at fixed hue. Low values must recede into the card background, not compete
with it.

### Diverging — signed values (weights, gradients, logit deltas)
Two hues meeting at a **neutral zero**. The project standard is **red = positive, blue =
negative**, endpoints Tailwind red-500 `rgb(239,68,68)` / blue-500 `rgb(59,130,246)`, with a
near-transparent slate midpoint. Critically, **alpha encodes magnitude** (`|t|·255`) so zero is
transparent — this is what makes the same canvas legible in light and dark themes. Normalise by
the largest absolute value in the tensor (`maxAbs`) so tiles are directly comparable, and show
`±maxAbs` in the legend. The shared implementation is `viz/heatmap.tsx` (`paintDiverging` +
`HeatmapTile` + `DivergingLegend`); `ModelWeights.tsx` (weight templates) and the Tensor route's
result view both use it.

### Status & semantics
`--primary` = active/headline · `--destructive` = error/failed run · `--muted-foreground` =
secondary text and inactive. Match the playground's capability panel (`routes/playground.tsx`).
The established **status-pill** pattern (see the training HUD) is
`bg-{color}-500/15 text-{color}-600 dark:text-{color}-400` — amber for running/pending,
emerald for done/ready, `destructive` for failed. HUD/overlay surfaces use
`bg-card/60`–`/70 backdrop-blur-md`.

### Rules
- **Never rely on color alone.** Pair it with a label, shape, position, or number
  (color-vision-deficiency safety). The weight legend spells out "blue = against, red = for".
- **One encoding per channel.** Don't use hue for both class *and* sign in one view.
- **Test both themes** before shipping — toggle `ThemeToggle` and confirm contrast.

---

## 5. Charts

Charts cover the **Performance** layer (loss/accuracy curves, latency, throughput
distributions) and aggregate views over `InferenceRun` metrics.

- **ECharts** for anything interactive, dense, or animated (training curves, large scatter,
  zoomable timelines). Import **only** through the lazy wrapper
  [`components/charts/EChart.tsx`](../../frontend/src/components/charts/EChart.tsx) via
  `lazy(() => import("@/components/charts/EChart"))` — the `echarts` bundle is heavy and must
  stay code-split out of the initial chunk.
- Small, composable marks (a sparkline, a single bar in a card) are hand-written **inline SVG** —
  a second charting library is not worth its weight for a 40px sparkline. Recharts used to be
  listed here as that option and was never imported once; it has been removed.
  [`components/telemetry/Sparkline.tsx`](../../frontend/src/components/telemetry/Sparkline.tsx)
  is the reference caller: `var(--chart-N)` works directly in SVG, so it needs no `getCSSVar()`
  round-trip and pulls in no chart chunk — which is the point in a panel whose design constraint
  is costing nothing ([telemetry-panel.md](../explanations/telemetry-panel.md) §3).
- Feed chart series from the **theme tokens** (`var(--chart-1)`…) so charts recolor with the
  theme; don't hard-code series colors. ECharts can't read CSS vars directly, so resolve them at
  runtime with `getCSSVar()` ([`lib/theme.ts`](../../frontend/src/lib/theme.ts)) keyed on the
  active theme. `LossChart`/`AccuracyChart` in `routes/training.tsx` do this via a
  `useChartTheme()` hook — copy that pattern for new ECharts views.
- Charts are the **Performance** layer only. Do **not** use a generic bar/line chart to depict
  model *structure* — structure is the stage/arrow schematic (§3). A histogram of weight values
  is fine (that's data about parameters); a "chart" standing in for the architecture is not.
- Keep axes labelled with units (`ms`, `tok/s`, `GFLOP/s`, `epoch`) and numbers `tabular-nums`.

---

## 6. Layout & composition patterns

Three composition patterns, in increasing ambition:

1. **Card** — the default. A `card.tsx` with header (identity), body (schematic or chart),
   footer (metrics). Use for registry listings, a single metric, a compact model summary.
2. **Schematic-as-stage** — the model *is* the page. A full-bleed background schematic on a
   pan/zoom canvas ([`viz/PanZoom.tsx`](../../frontend/src/components/viz/PanZoom.tsx):
   drag to pan, wheel to scroll, ⌘/Ctrl-wheel to zoom, double-click to fit), with controls and
   readouts floating in `dialog`/`popover`/`sheet` overlays and the loss/accuracy charts in a
   collapsible HUD. Use for the "explore this model" experience. This is the Training route.
3. **Split inspect** — schematic on one side, live runtime detail (inputs/outputs/activations)
   on the other. Use for interactive inference (LLM chat + token view, vision + camera).

`PanZoom` is a shared primitive, not a Training-page part — it transforms whatever children it
is given and never inspects them. `/graph` is its second caller: the Cora canvas is painted at a
**fixed 720 px square** and pan/zoomed inside the OUTPUT band rather than redrawn to fit the
column, so 2708 nodes can be read community by community instead of only as a whole. Painting
larger than the box it is shown in also supersamples at rest. Frame the *viewport*, not the
content — a canvas that carries its own border draws a second frame that pans away.

Whichever pattern: the `AppLayout` sidebar/navbar stays untouched, overlays use the shadcn/ui
Base UI primitives (remember: `render` prop, no `asChild`; `ref` is a plain prop — see [`frontend.md`](frontend.md)),
and heavy per-pixel drawing goes to `<canvas>`, heavy compute goes to the Web Worker.

---

## 7. Accessibility & performance

**Accessibility**
- Every canvas/heatmap gets a descriptive `aria-label` (`Weight template for digit 3`).
- Never encode meaning in color alone (§4). Provide the legend and numeric labels.
- Numeric readouts use `tabular-nums` so values don't reflow as they animate.
- Interactive overlays (dialogs, popovers) inherit Base UI's focus management — don't
  re-implement it.

**Performance**
- Per-pixel imagery (weights, activations, attention) → `<canvas>` + `putImageData`, **not**
  hundreds of DOM nodes. Use `[image-rendering:pixelated]` and a small intrinsic size scaled up
  with CSS.
- **Memoise normalization** (e.g. `maxAbs`) with `useMemo` keyed on the tensor — recompute only
  when weights change, not every render.
- **Separate what moves from what doesn't.** On a surface repainted per epoch or per frame, the
  static layer (a graph's edges, an axis, a backdrop) belongs in an offscreen canvas keyed on
  the box size and blitted under each repaint. Redrawing it every frame is work spent producing
  an identical picture.
- Live weight/activation streams must arrive via the worker's transferred `ArrayBuffer`s
  (zero-copy); never round-trip large tensors through React state. The training path already
  does this — the worker streams a `WeightSnapshot` (`{ epoch, weights, bias }`, see
  `webgpu/workerClient.ts`) that `ModelWeights` renders directly.
- Charts stay lazy-loaded (§5). Don't pull `echarts` into a route's initial chunk.

---

## 8. Checklist — adding a visualization for a new model

When you add a model (see [`../guides/adding-a-model.md`](../guides/adding-a-model.md)), its
visualization should:

- [ ] Render **Identity** from the `ModelCard` (name, `titleCase(task)`, `formatBytes(size)`, license, visibility).
- [ ] Render **Structure** as a stage/arrow schematic driven by real `config` shapes — no GPU required.
- [ ] Render **Parameters** (if applicable) as canvas heatmap tiles with a diverging legend and `±maxAbs`.
- [ ] Render **Runtime** (if interactive) from worker results, streamed, off the main thread.
- [ ] Render **Performance** with the lazy `EChart` wrapper (or inline SVG for a sparkline), series colored from `--chart-*`.
- [ ] Reuse the `Stage` / `Arrow` / `ParamChip` / heatmap / `Legend` primitives — don't fork them.
- [ ] Pass **both themes** and **every WebGPU status** (structure still shows with no device).
- [ ] Give canvases `aria-label`s and pair every color with a label/number.
- [ ] If the result only means something **against a reference**, draw the reference — a
      comparison, not a caption, and computed by the page rather than asserted in prose.
- [ ] If a control changes only the **reading** of a result, re-derive; never re-run. A
      camera or a viewport re-frames on a new *result*, not on a re-derivation.
- [ ] If the visualization needs a GPU, **say so when there isn't one** and show whatever
      you can without it. `detectWebGPU()` returns a status; it never throws.

---

## Related

- In-browser inference pipeline: [`../explanations/webgpu-inference.md`](../explanations/webgpu-inference.md)
- Adding a model (kernel + registry entry): [`../guides/adding-a-model.md`](../guides/adding-a-model.md)
- Model/run API shapes: [`api-contracts.md`](api-contracts.md)
- Task taxonomy: [`../model-task-categories.md`](../model-task-categories.md)
- System architecture: [`../explanations/architecture.md`](../explanations/architecture.md)
</content>
