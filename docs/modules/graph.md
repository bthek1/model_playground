# Graph learning (`/graph`, `/link-prediction`, `/graph-classification`)

Roadmap: [`docs/roadmaps/graph.md`](../roadmaps/graph.md).

The other carve-out, and the opposite one: there is **no checkpoint at all**. A graph
neural network is one sparse gather repeated a few times, so the model is written as WGSL
and trained in the tab. `lib/cora.ts` + `lib/data/cora.bin` (the dataset),
`lib/graphLayout.ts`, `webgpu/gnn.ts` + `webgpu/gat.ts` (the model and its backward pass),
`webgpu/shaders/gnn_aggregate.wgsl` + `webgpu/gnnRuntime.ts` (the kernel), and
`webgpu/graphSession.ts` (the worker side). See [`docs/roadmaps/graph.md`](../roadmaps/graph.md).

- **Message passing is one scaled gather**, `out[i] = α_i Σ_{j ∈ N(i) ∪ {i}} β_j x[j]`, and
  GCN / GraphSAGE / GIN are just a choice of the two scale vectors. Three invariants, all
  of which fail *silently*: the **self-loop is not stored** and is added by the kernel
  (`A_hat = A + I`; storing it double-counts), the **graph must be symmetric** because that
  is what makes the backward pass's `Âᵀ` the same kernel with α and β swapped, and you must
  **project before you gather** (`Â(XW)`, never `(ÂX)W` — 2708×16 versus 2708×1433).
  `lib/cora.test.ts` asserts the first two over the real committed binary.
- **GAT is not a scale vector, and the roadmap was wrong to say it was.** Its coefficients
  are learned per *edge* from the features, the layer owns two vectors, and the gradient
  flows into the features twice. It goes through the `Propagator` seam instead, and its
  gather deliberately **does not** use the shader: it is O(|E|·d) ≈ 0.2 ms next to a
  2708×1433×16 projection that already runs on the GPU. The page says which half runs where.
- **A wrong aggregation still produces a falling loss and a plausible accuracy curve.** The
  guard is a **finite-difference gradient check** per architecture (`webgpu/gnn.test.ts`),
  plus a GPU-vs-CPU kernel cross-check in `e2e/specs/webgpu/graph.spec.ts`. Two things that
  check needed: it runs at a **generic point** (zero-init biases put some preactivations
  exactly on ReLU's kink, where a central difference reports half the gradient), and it
  needs a **dropout pass**, because the masked input transpose is unreachable without one.
- **Cora is bundled sparse-encoded, 161 KB.** Dense f32 features are 15.5 MB; the matrix is
  1.27% dense with every stored value 1. `scripts/prepare-cora.mjs` rebuilds it and prints
  its header. Input dropout is worth several points (0.754 → 0.776) and is affordable only
  because `prepareInput` records where the 49 216 nonzeros land in **both** layouts —
  re-masking and re-transposing 3.9 M elements per epoch would cost more than the model.
- **The layout is the expensive part, not the model** (~900 ms vs ~2 s). Computed once in
  the worker and never recomputed: changing the architecture or the depth re-trains, and
  must never re-lay-out. The features never cross `postMessage` — the worker fetches and
  decodes the dataset itself and sends back only what the canvas draws (~80 KB).
- **Oversmoothing needs a number, and the obvious one is wrong.** Mean pairwise cosine over
  all node pairs does *not* move monotonically with depth on real Cora; similarity between
  **adjacent** nodes does (0.947 → 0.978 as accuracy falls 0.78 → 0.52). Rows are normalised
  first so shrinkage is not mistaken for smoothing. **GIN's collapse is a different failure**
  — unnormalised sum overflows and ReLU zeroes everything — so `deadFraction` is reported
  separately and the page refuses to call it oversmoothing.
- **A gradient check does not pin a forward pass, and a canvas hides its geometry.** Two
  gaps worth knowing before writing the next kernel or the next visualization: GAT's
  finite-difference checks pass even if the softmax is normalised over the wrong set, so
  `gat.test.ts` asserts the property (every output is a convex combination of its closed
  neighbourhood) and calibrates it by zeroing the attention vectors, which must collapse the
  layer to an exact mean. And happy-dom gives a canvas **no 2D context and no
  `ResizeObserver`**, so a component test reaches only the guarded early-returns — pull the
  geometry out as a pure function (`GraphCanvas.layoutToPixels`) or it is untested. Doing that
  immediately surfaced a drawing centred and then shifted again by half the padding.
- **`e2e/specs/webgpu/` was skipping everywhere, on every machine.** The fixture probed
  `navigator.gpu` from `about:blank`, whose opaque origin is not a secure context, so the
  probe always said `unsupported`. It now probes from a served origin, and the webgpu
  project passes `--enable-unsafe-swiftshader` so a runner with no `/dev/dri` still executes
  real WGSL. If you add a kernel, that is what will check it.
- **Link prediction (`/link-prediction`) is the second page on this path, and its one bug fails
  *upward*.** Same Cora, same kernels, a decoder instead of a classifier
  (`score(u,v) = z_u · z_v` through a sigmoid) — but the supervision is on **edges**, so the
  held-out citations must leave the **graph**, not just the loss. An encoder still allowed to
  aggregate over an edge it is later scored on has already averaged the endpoints together and
  answers from memory: test AUC goes to ~0.99 and the page looks *better*. `lib/edgeSplit.ts` owns
  that, and three consequences are silent on their own — **both directed copies** go (the backward
  pass's `Âᵀ` needs symmetry), the **degrees are recomputed** (`archScales` builds `D^-1/2` from
  them, so a stale degree leaks the edge's existence into the normalisation), and an edge whose
  removal would **isolate** an endpoint is kept instead. Negatives are rejected against the **full**
  graph: a pair that is really a held-out citation is mislabelled, not negative.
- **The decoder's gradient is the half-right kind.** A pair scatters into **both** endpoints' rows;
  updating only one still produces a falling loss and a rising AUC. `linkPredictor.test.ts` pins it
  with finite differences over encoder *and* decoder, per architecture.
- **The metric is AUC (with AP beside it), and the E2E assertion is a band, not a floor** —
  above 0.85, below 0.985, because leakage is the failure and a floor would pass more comfortably
  *with* the bug (`just fe-e2e-link`).
- **Do not inherit a sibling page's hyperparameters.** `/graph` regularises hard for 140 labelled
  nodes; this page has ~4500 supervised edges and the same settings cost it 0.19 of AUC —
  measured 0.737 against 0.925 on the same split. Reuse that looks like a decision is often an
  inheritance; run it.
- **Graph classification (`/graph-classification`) completes the category, and its lesson is a
  *number*, not a kernel.** 1113 PROTEINS graphs, one label each. PROTEINS is 663/450, so a
  classifier that ignores the molecule scores **0.598** — and the class prior is the easiest
  thing in the dataset to learn, so that is precisely what a broken readout or a mis-built
  union produces. The **majority baseline is rendered beside every accuracy**, travels *inside*
  the metrics so the two can never come from different splits, and the E2E assertion is
  "above the baseline", not above chance (`just fe-e2e-graphcls`). A metric owes its null
  model on screen wherever one exists.
- **The whole dataset is one graph.** Batching graph classification is a block-diagonal
  **disjoint union** plus a node→graph vector — 43 471 nodes, smaller than the Cora matmul
  `/graph` already runs — so there is no mini-batching and no second code path. The bug a
  union can have is an edge leaking into the next graph's node range: two proteins share a
  neighbourhood, the model trains happily, nothing downstream notices. `lib/proteins.test.ts`
  asserts it directly, and `buildUnion` **checks** symmetry and self-loop-freedom per graph
  rather than assuming them.
- **The readout needs no parameters**, because mean pooling and a linear layer commute
  (`mean(W·h) = W·mean(h)`): read out the *logits* and §3.4's entire new arithmetic is one
  reduction and its adjoint. Sum and mean differ by the `1/n_g` that makes one size-invariant
  — invisible in a loss curve — so the finite-difference check runs over four architectures ×
  both modes, plus a model-free adjoint identity.
- **It is the only route in the repo that downloads a *dataset*** (2.06 MB from the Hub,
  cached in IndexedDB). A `curl -I` with no `Origin` header makes huggingface.co look like it
  refuses cross-origin reads; send the header and it echoes the caller's origin.
