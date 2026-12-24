# Graph Machine Learning in the Browser (WebGPU or CPU)

> The record for **Other → Graph Machine Learning** in
> [`taskTaxonomy.ts`](../../frontend/src/components/layout/taskTaxonomy.ts): what shipped, the
> measurements, and the tests. The rules to follow when you edit the code are in
> [`modules/graph.md`](../modules/graph.md).

| Roadmap section | Route | Status |
|---|---|---|
| Node classification on Cora (§3.1) | [`/graph`](../../frontend/src/routes/graph.tsx) | **Shipped**: GCN, GraphSAGE, GIN, GAT ([#26](https://github.com/bthek1/model_playground/issues/26)) |
| Oversmoothing (§3.2) | [`/graph`](../../frontend/src/routes/graph.tsx) | **Shipped**: the depth slider, and a number behind it (#26) |
| Link prediction (§3.3) | [`/link-prediction`](../../frontend/src/routes/link-prediction.tsx) | **Shipped**: 0.925 test AUC on Cora ([#28](https://github.com/bthek1/model_playground/issues/28)) |
| Graph classification (§3.4) | [`/graph-classification`](../../frontend/src/routes/graph-classification.tsx) | **Shipped**: PROTEINS, scored against its majority baseline ([#29](https://github.com/bthek1/model_playground/issues/29)) |

**The category is complete: 4 of 4.** (The research began as issue
[#3](https://github.com/bthek1/model_playground/issues/3).)

A graph neural network is one sparse gather repeated a few times. There is no Hugging Face pipeline,
no ONNX mirror and no checkpoint worth downloading, so the model is WGSL and trains in front of the
user. Cora is 2708 nodes and 5278 citations, it ships inside the app, and a 2-layer GCN trains on it
in a couple of seconds, so the whole graph is on screen while it learns.

---

## The feasibility bar this file is filtered by

The two tests are in [`modules/audio.md`](../modules/audio.md#the-feasibility-bar). Here both are
met by construction: the model *is* WGSL, and there is no checkpoint. The category's only download is
a **dataset**, PROTEINS at 2.06 MB (§3.4).

---

## 1. The core stack

No new dependency. These routes share the raw-WebGPU pipeline and add one shader.

| Piece | Where |
|---|---|
| The dataset | [`lib/cora.ts`](../../frontend/src/lib/cora.ts) + `lib/data/cora.bin`, built by [`scripts/prepare-cora.mjs`](../../frontend/scripts/prepare-cora.mjs) (`just fe-data-cora`) |
| The layout | [`lib/graphLayout.ts`](../../frontend/src/lib/graphLayout.ts) |
| The message-passing kernel | [`webgpu/shaders/gnn_aggregate.wgsl`](../../frontend/src/webgpu/shaders/gnn_aggregate.wgsl) + [`webgpu/gnnRuntime.ts`](../../frontend/src/webgpu/gnnRuntime.ts) |
| The dense projection | the existing [`webgpu/shaders/matmul.wgsl`](../../frontend/src/webgpu/shaders/matmul.wgsl), unchanged |
| The model and its backward pass | [`webgpu/gnn.ts`](../../frontend/src/webgpu/gnn.ts), and [`webgpu/gat.ts`](../../frontend/src/webgpu/gat.ts) for attention |
| The worker-side session | [`webgpu/graphSession.ts`](../../frontend/src/webgpu/graphSession.ts), inside [`webgpu/worker.ts`](../../frontend/src/webgpu/worker.ts) |
| The page | [`routes/graph.tsx`](../../frontend/src/routes/graph.tsx), [`hooks/useGraphTraining.ts`](../../frontend/src/hooks/useGraphTraining.ts), [`components/graph/GraphCanvas.tsx`](../../frontend/src/components/graph/GraphCanvas.tsx) |

The pipeline is `getGPUDevice()` → `createComputePipeline(wgsl)` → storage buffers →
`dispatchWorkgroups` → `readBackFloat32`. `runtime.ts` is the reference caller.

---

## 2. Message passing is one scaled gather

Everything except GAT reduces to a gather over the graph's CSR arrays:

```
out[i] = α_i · Σ_{j ∈ N(i) ∪ {i}} β_j · x[j]
```

| Architecture | α_i | β_j | Aggregation | Test accuracy, 2 layers |
|---|---|---|---|---|
| **GCN** | `1/√(deg_i+1)` | `1/√(deg_j+1)` | symmetric, `D^-1/2 (A+I) D^-1/2` | 0.78 |
| **GraphSAGE** | `1/(deg_i+1)` | `1` | mean, `D^-1 (A+I)` | 0.80 |
| **GIN** | `1` | `1` | sum, `(A+I)`, ε = 0 | 0.74 |
| **GAT** | per edge, below | | attention | 0.69 |

One shader serves the forward and backward passes, because `A + I` is symmetric:
`(α_i β_j)ᵀ = α_j β_i`. The invariants behind that are in
[`modules/graph.md`](../modules/graph.md#the-kernel).

### GAT is not one of them, and the roadmap was wrong about that

GAT computes an edge's coefficient *from the features being propagated*:

```
e_ij = LeakyReLU(a_srcᵀ s_i + a_dstᵀ s_j)      α_ij = softmax over j ∈ N(i) ∪ {i}
```

The coefficient is per **edge**, the layer owns two learnable vectors, and the gradient reaches the
features twice: through the values and through the softmax.

The seam that keeps the trainer's loop the same for all four is
[`Propagator`](../../frontend/src/webgpu/gnn.ts): `forward`, `backward` and any parameters the layer
owns.

GAT's gather runs on the CPU: 10 556 edges by 16 features is about 0.2 ms, and a shader would have to
carry a per-edge softmax and its backward pass. The backward pass needs no reverse-edge index. Every
term that would need one accumulates into a dense per-node buffer, and the loop visits each directed
edge once.

---

## 3. What is built, and what is not

### 3.1 Node classification on Cora — **shipped**

2708 machine-learning papers, 5278 citations, a 1433-word binary bag-of-words each, seven topics, and
**20 labelled papers per topic** (140 of 2708). Every node is coloured by its predicted class, and the
colours settle into communities as labels propagate. SELECT holds the four architectures. RUN holds
the depth, 2 to 8.

- **Cora is bundled sparse, at 161 KB.** Dense float32 features are 2708 × 1433 × 4 = 15.5 MB. The
  matrix is 1.27 % dense and every stored value is 1, so it is CSR with u16 column indices and no
  values array. `scripts/prepare-cora.mjs` rebuilds it from the LINQS release and prints its header.
- **`decodeCora` refuses** a bad magic number, an unknown version, a truncated file and trailing
  bytes. A graph decoded at the wrong offset still trains and still draws an accuracy curve.
- **The split is ours, not Planetoid's.** The recipe is the same (20 per class / 500 / 1000), but the
  node order comes from `cora.content`. Do not compare the numbers with a published table.
- **Input dropout scores 0.776, against 0.754 without it.**
- **The layout takes about 900 ms**, against a couple of seconds of training. It runs once.

### 3.2 Oversmoothing — **shipped**, and it needed a number

Stacking layers drives every node representation toward the same vector, which is why deployed GNNs
are shallow. The page shows it with a **depth slider**. GCN, 200 epochs, on Cora:

| Layers | Test accuracy | Neighbour similarity |
|---|---|---|
| 2 | 0.776 | 0.947 |
| 4 | 0.687 | 0.958 |
| 6 | 0.496 | 0.973 |
| 8 | 0.518 | 0.978 |

- **Mean cosine over *all* node pairs is the wrong metric.** It is not monotonic with depth (0.720,
  0.643, 0.663, 0.579, 0.677), because class separation dominates it. Similarity between **adjacent**
  nodes is monotonic. Up to a constant it is the Dirichlet energy of the row-normalised
  representations, which is the literature's measure.
- **Depth is a RUN control and re-trains**, because it changes what the model is asked. The colour
  switch beside the graph only re-reads the result.
- **GIN's collapse is not oversmoothing.** Its sum multiplies activations by about the mean degree per
  layer. At 8 layers test accuracy is 0.064 and *every* representation is dead, so smoothness is
  undefined. The page names the failure when `GnnMetrics.deadFraction` passes one half.

### 3.3 Link prediction — **shipped**

The encoder is §3.1's `GnnTrainer`. The decoder is `score(u,v) = z_u · z_v` through a sigmoid. There
is no new kernel and no new dataset. The correctness surface is the **split**
([`lib/edgeSplit.ts`](../../frontend/src/lib/edgeSplit.ts)). Its leakage rules are in
[`modules/graph.md`](../modules/graph.md#link-prediction).

- **Keeping edges that would isolate an endpoint matters on Cora:** it has up to 485 degree-1 nodes.
- **The layout uses the *training* graph.** It leaks nothing either way, but a full-graph layout pulls
  held-out pairs together, and a correct prediction then looks like a flattering picture.
- **The metric is AUC, with AP beside it.** An accuracy needs a threshold, and the class balance here
  is a sampling choice. At 1:1 sampling, AUC is the probability that a real citation outranks a pair
  that is not one, and the page prints that sentence.
- **The recipe was measured.** This page has about 4500 supervised citations, against `/graph`'s 140
  labelled papers. On one split and seed:

  | Recipe | Test AUC |
  |---|---|
  | `/graph`'s (dropout 0.5, decay 5e-4, 32-wide, 150 epochs) | 0.737 |
  | GAE's (no dropout, no decay, 32→16, 150 epochs) | 0.879 |
  | …at 250 epochs | 0.906 |
  | …plus light dropout of 0.2 (**what ships**) | **0.925** |

  Kipf's published GAE result on Cora is 0.910.
- **Candidates are scored once, after the last epoch.** `topCandidates` walks all 3.7 M non-pairs and
  keeps `k` in an insertion-sorted list. Storing every score would cost 30 MB. It skips pairs that are
  already citations, or they would fill the list.
- **The embeddings cross `postMessage`** (346 KB), so clicking two papers scores them with a local dot
  product, even while the worker is busy.

### 3.4 Graph classification — **shipped**

`graphs-datasets/PROTEINS`: 1113 protein structures, one label each (enzyme or not). It is the only
page here with a real LOAD state, because it downloads the dataset.

- **The majority baseline (`baselineAcc`) is 0.598** (663 enzymes to 450 non-enzymes). Published GNNs score 0.73-0.76.
  The scoreboard shows the baseline as a column, a note states the margin in points, and the chart
  draws it as a line.
- **The union of all 1113 graphs is 43 471 nodes and 162 088 directed entries**, smaller in every
  dimension than `/graph`'s matmul. So one union replaces PyG's per-batch ones.
- **PROTEINS already meets both kernel invariants**: every graph is symmetric and none stores a
  self-loop. `buildUnion` checks per graph and names the offender.
- **The readout is one reduction and its adjoint.** A final layer of width `nClasses` followed by a
  pool equals pooling and then classifying. The page says it is a single linear readout, because GIN's
  paper uses an MLP over summed per-layer representations.
- **Sum and mean are both offered.** Mean is invariant to graph size and sum is not, and enzymes are
  bigger, so size is signal. The model-free check is `⟨pool(h), d⟩ = ⟨h, poolᵀ(d)⟩`.
- **The gallery shows forty-eight held-out molecules**, outlined green or red. Layouts are computed
  **one per tile on demand**, because all 1113 would take a second. The tile geometry is a pure
  function that handles two cases: it fits each graph to its own extent (or a four-residue chain is a
  dot in the corner), and it does not divide by zero on the single-node proteins in the dataset.

---

## 4. Feasibility summary

| Piece | In-browser? | How | Best backend |
|---|---|---|---|
| **Building the graph tensors** | Yes | CSR, bundled with the app | main thread / worker |
| **GCN, GraphSAGE, GIN** | **Shipped** | one WGSL scaled-gather shader for all three | WebGPU |
| **GAT** | **Shipped** | attention in TS, projections on the GPU | WebGPU + CPU |
| **Oversmoothing** | **Shipped** | a depth slider over the same model | WebGPU |
| **Link prediction** | **Shipped** | dot products over the node embeddings | WebGPU |
| **Graph classification** | **Shipped** | pooling plus a runtime dataset fetch | WebGPU |
| Large-graph training (millions of nodes) | No | sampling and partitioning are a different system | server |

**A machine without WebGPU runs the same arithmetic, more slowly.** The CPU aggregation is the
reference the WGSL kernel is checked against. The page says which one a run will use before it starts.

---

## 5. Memory and performance notes

- **Use CSR, never an adjacency matrix.** Cora dense is 2708 × 2708 f32, 29 MB, against about 40 KB.
- **Upload the graph once.** `rowPtr`, `colIdx` and the scale vectors stay in storage buffers for the
  run. Only features and weights move per epoch. Output buffers are cached by size, so a run allocates
  two.
- **Read back once per epoch at most.** `readBackFloat32` stalls the pipeline. Metric updates are
  batched to animation frames on the main thread.
- **Draw on one canvas.** 2708 SVG circles do not animate. Edges are painted once into an offscreen
  layer, because only the colours change.
- **Draw at a fixed square and pan/zoom it.** The canvas is 720 px inside
  [`viz/PanZoom.tsx`](../../frontend/src/components/viz/PanZoom.tsx), which supersamples it at rest.
  The *viewport* carries the frame: a border on the canvas would pan away.
- **Free buffers with `releaseBuffer`**, so the system panel's ledger stays correct. There is nothing
  else to dispose. The GPU device is memoised and shared with `/tensor` and `/training`.

---

## 6. Testing, and what each level actually catches

A wrong aggregation produces a falling loss and a plausible accuracy curve, so the tests are arranged
around that.

| Level | What it catches |
|---|---|
| [`lib/cora.test.ts`](../../frontend/src/lib/cora.test.ts) | a mis-parsed dataset: asymmetric edges, a stored self-loop, a bad split, features that don't normalise. Runs over the **real** committed binary |
| [`lib/graphLayout.test.ts`](../../frontend/src/lib/graphLayout.test.ts) | non-determinism, NaN coordinates, a layout that collapses to a point |
| [`webgpu/gnn.test.ts`](../../frontend/src/webgpu/gnn.test.ts) | **a wrong backward pass**, by finite differences, for every architecture at 1–3 layers, with and without dropout |
| [`webgpu/gnnRuntime.test.ts`](../../frontend/src/webgpu/gnnRuntime.test.ts) | a malformed graph reaching the GPU, before any device work |
| [`webgpu/gat.test.ts`](../../frontend/src/webgpu/gat.test.ts) | attention that is not attention: the convex-combination property of the forward pass |
| [`webgpu/graphSession.test.ts`](../../frontend/src/webgpu/graphSession.test.ts) | a second layout on a second load, a cancel surfacing as a failure, the feature matrix escaping the worker |
| [`lib/random.test.ts`](../../frontend/src/lib/random.test.ts) | a stream that moves between runs, and Box–Muller's `log(0)` |
| [`hooks/useGraphTraining.test.ts`](../../frontend/src/hooks/useGraphTraining.test.ts) | a re-entrant load, a depth point stacking instead of replacing, a leaked worker |
| [`components/graph/GraphCanvas.test.tsx`](../../frontend/src/components/graph/GraphCanvas.test.tsx) | an off-centre or stretched drawing, via the pure coordinate mapping |
| [`lib/edgeSplit.test.ts`](../../frontend/src/lib/edgeSplit.test.ts) | **leakage**: a held-out citation left in the training CSR, an asymmetric rebuild, a stale degree, a "negative" that is really an edge |
| [`webgpu/linkPredictor.test.ts`](../../frontend/src/webgpu/linkPredictor.test.ts) | a **half-right decoder gradient** that updates one endpoint only, and an AUC that is not an AUC |
| [`lib/proteins.test.ts`](../../frontend/src/lib/proteins.test.ts) | a mis-built **disjoint union**, an asymmetric or self-looped input graph, an unstratified split, a baseline read off the wrong split |
| [`webgpu/graphPool.test.ts`](../../frontend/src/webgpu/graphPool.test.ts) | **a wrong pooling adjoint**, via finite differences per architecture × readout, plus the adjoint identity |
| [`__tests__/routes/graph.test.tsx`](../../frontend/src/__tests__/routes/graph.test.tsx) | the page contract: four slots, nothing runs on mount, a control that shouldn't run doesn't |
| [`e2e/specs/webgpu/graph.spec.ts`](../../frontend/e2e/specs/webgpu/graph.spec.ts) | the WGSL kernel disagreeing with the CPU reference, and (`@slow`, `just fe-e2e-graph`) a real training run pinned by an **accuracy floor** |

The checks were shown to fail when they should:

- Corrupting the `nzT` mapping fails the six dropout cases of the gradient check and passes the rest.
- Dropping the self-loop from the shader moves the kernel check's worst error from under 1e-5 to 0.87.

Unlike the audio and vision suites, these unit tests **can** catch a broken model, because no network
or ONNX session is mocked. Only the E2E specs execute WGSL.

---

## 7. Reference

- [`src/webgpu/`](../../frontend/src/webgpu/): `getGPUDevice`, `createComputePipeline`,
  `readBackFloat32`, the matmul and elementwise shaders, and `worker.ts`.
- `detectWebGPU()` ([`webgpu/capabilities.ts`](../../frontend/src/webgpu/capabilities.ts)) never
  throws. `navigator.gpu` needs a **secure context**, so a plain-HTTP LAN origin hides WebGPU, and
  Firefox needs `dom.webgpu.enabled`. See [`webgpu-inference.md`](../explanations/webgpu-inference.md).
- Datasets: Cora, bundled. `graphs-datasets/PROTEINS`, fetched at runtime.
- Page construction: [`adding-a-task-page.md`](../guides/adding-a-task-page.md) and
  [`model-visualization.md`](../standards/model-visualization.md).
