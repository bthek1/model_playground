# Graph learning (`/graph`, `/link-prediction`, `/graph-classification`)

There is **no checkpoint**. The model is WGSL and trains in the tab. Datasets, tables and
measurements are in [`roadmaps/graph.md`](../roadmaps/graph.md).

| Piece | File |
|---|---|
| Dataset | `lib/cora.ts`, `lib/data/cora.bin` |
| Layout | `lib/graphLayout.ts` |
| Model and backward pass | `webgpu/gnn.ts`, `webgpu/gat.ts` |
| Kernel | `webgpu/shaders/gnn_aggregate.wgsl`, `webgpu/gnnRuntime.ts` |
| Worker side | `webgpu/graphSession.ts` |

## The kernel

Message passing is one scaled gather, `out[i] = α_i Σ_{j ∈ N(i) ∪ {i}} β_j x[j]`. GCN, GraphSAGE and
GIN differ only in the two scale vectors. Three invariants fail **silently**:

- **Do not store the self-loop.** The kernel adds it (`A_hat = A + I`), so a stored one counts twice.
- **Keep the graph symmetric.** The backward pass's `Âᵀ` is the same kernel with α and β swapped, and
  that holds only for a symmetric graph.
- **Project before you gather:** `Â(XW)`, never `(ÂX)W`. That is 2708×16 instead of 2708×1433.

`lib/cora.test.ts` asserts the first two over the committed binary.

**GAT is not a scale vector.** Its coefficients are learned per *edge*, so it uses the `Propagator`
seam. Its gather stays on the CPU on purpose: it is O(|E|·d), about 0.2 ms, beside a 2708×1433×16
projection that runs on the GPU. The page says which half runs where.

## Correctness checks

- **A wrong aggregation still gives a falling loss and a plausible accuracy curve.** Guard every
  architecture with a **finite-difference gradient check** (`webgpu/gnn.test.ts`) and a GPU-vs-CPU
  kernel check (`e2e/specs/webgpu/graph.spec.ts`).
- **Run the gradient check at a generic point.** Zero-init biases put some preactivations exactly on
  ReLU's kink, where a central difference reports half the gradient.
- **Run it with dropout too.** The masked input transpose is unreachable without it.
- **A gradient check does not pin a forward pass.** A softmax over the wrong set still passes. So
  `gat.test.ts` asserts that every output is a convex combination of its closed neighbourhood, and
  that zeroed attention vectors give an exact mean.
- **Extract canvas geometry as a pure function** (`GraphCanvas.layoutToPixels`). happy-dom has no 2D
  context and no `ResizeObserver`, so a component test reaches only the early returns.
- **Probe `navigator.gpu` from a served origin, never `about:blank`.** Its opaque origin is not a
  secure context, so every spec in `e2e/specs/webgpu/` once skipped itself. The project also passes
  `--enable-unsafe-swiftshader`, so a runner with no `/dev/dri` still executes WGSL.

## `/graph`

- **Never recompute the layout.** It costs about 900 ms and runs once in the worker. A new
  architecture or depth re-trains and must not re-lay-out.
- **The features never cross `postMessage`.** The worker decodes the dataset and sends back only what
  the canvas draws (about 80 KB).
- **Mask input dropout through `prepareInput`.** It records where the 49 216 nonzeros land in **both**
  layouts. Re-masking 3.9 M elements per epoch would cost more than the model. Dropout is worth
  0.754 → 0.776.
- **Measure oversmoothing between adjacent nodes.** Mean cosine over *all* pairs does not move
  monotonically with depth on Cora. Adjacent similarity does (0.947 → 0.978 as accuracy falls
  0.78 → 0.52). Normalise rows first, so shrinkage is not read as smoothing.
- **GIN's collapse is a different failure.** Its unnormalised sum overflows and ReLU zeroes
  everything. Report `deadFraction` separately, and do not call it oversmoothing.

## `/link-prediction`

- **Remove the held-out citations from the graph, not only from the loss.** This bug fails *upward*:
  an encoder that aggregates over an edge it is scored on answers from memory, and test AUC goes to
  about 0.99. `lib/edgeSplit.ts` owns the split, with three silent consequences:
  - **Both directed copies** go, because `Âᵀ` needs symmetry.
  - **Degrees are recomputed.** `archScales` builds `D^-1/2` from them, so a stale degree leaks the
    edge.
  - An edge whose removal would **isolate** an endpoint stays.
- **Reject negatives against the full graph.** A pair that is a held-out citation is mislabelled, not
  negative.
- **The decoder's gradient scatters into both endpoints' rows.** Updating one still gives a falling
  loss and a rising AUC. `linkPredictor.test.ts` checks encoder and decoder per architecture.
- **Assert a band, not a floor:** AUC above 0.85 and below 0.985 (`just fe-e2e-link`). A floor passes
  more easily with the leak.
- **Do not inherit a sibling page's hyperparameters.** `/graph`'s settings score 0.737 here, against
  0.925 on the same split.

## `/graph-classification`

- **Show the majority baseline beside every accuracy.** PROTEINS is 663/450, so ignoring the molecule
  scores **0.598**, and a broken readout or union produces exactly that. The baseline travels *inside*
  the metrics, so both come from one split. `just fe-e2e-graphcls` asserts "above the baseline".
- **The whole dataset is one graph:** a block-diagonal disjoint union of 43 471 nodes plus a
  node→graph vector. There is no mini-batching.
- **An edge that leaks into the next graph's node range is invisible.** The model still trains.
  `lib/proteins.test.ts` asserts against it, and `buildUnion` **checks** symmetry and self-loops per
  graph.
- **The readout has no parameters**, because `mean(W·h) = W·mean(h)`: pool the *logits*. Sum and mean
  differ by a `1/n_g` that no loss curve shows, so the gradient check covers four architectures × both
  modes, plus an adjoint identity.
- **It is the only graph page with a download:** 2.06 MB from the Hub, cached in IndexedDB.
- **Test Hub CORS with an `Origin` header.** Without one, `curl -I` makes huggingface.co look as if it
  refuses cross-origin reads. With one, it echoes the caller's origin.
