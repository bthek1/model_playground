# Tabular models (`src/tabular/`)

Routes: `/tabular-classification`, `/tabular-regression`.

There are no weights here. The model is **fitted in the tab on the user's own CSV**, so the question
is whether the *training* fits. Nothing is downloaded or uploaded. The model ladder, the timings and
the sample results are in [`docs/roadmaps/tabular.md`](../roadmaps/tabular.md). Test traps shared
with the forecasting page are in [`forecast.md`](forecast.md#test-traps-shared-with-the-tabular-pages).

## Data and parsing

- **No row type exists anywhere in the module.** The dataset is the memory budget: one
  `Float32Array` per column, a `string[]` level table for a categorical column, and an explicit
  `Uint8Array` missing mask. The parser is ours because `papaparse` returns an array of row objects.
- **Never use a sentinel for a missing value.** `NaN` and `0` are both real values in real data.
- **`Number("")` is `0`.** One empty cell would become a real zero and shift every mean, split
  threshold and coefficient for that column, with nothing failing.
- **Reject a ragged row with its line number. Never pad it.** Padding fits a model on shifted
  columns, which trains happily and is wrong everywhere.
- **Skip blank lines on a multi-column file. Keep them as a missing value on a single-column file.**
  There the two are the same characters, and only the width decides.
- **Caps live in `limits.ts`:** `MAX_ROWS = 50_000`, boosting depth 6, forest depth 12. Boosting at
  depth 6 set them: 12 s at 50 000 rows, 51 s at 200 000.
- **Sample rows past the cap evenly. Never truncate to a prefix.** The first 50 000 rows of a file
  sorted by date is a different dataset.
- **The parse has its own one-shot worker.** `ModelResponse`'s `ready` carries only
  `{ model, backend }`, so a parse on Machine A could not return the column list. The page needs the
  columns *before* it can offer a target.
- **Load the bundled CSVs by dynamic `import()`, not static `?raw`.** They are ~97 KB that no
  minifier compresses, and one static importer anywhere puts them in the entry chunk.
  `npm run check:bundle` fails on that.
- **Persist nothing and upload nothing.** `lib/mnistCache.ts` and `lib/proteinsCache.ts` may cache to
  IndexedDB because they hold public benchmarks. This would be someone's payroll. A reload loses the
  file by design. No route posts an `InferenceRun`: `createInferenceRun` has no caller in `src/`.
  Tests spy on `fetch`, `indexedDB.open` and `Storage.setItem` during a real fit.

## The fit

- **FIT is LOAD relabelled by the route, and the fit itself is a `run`.** Do not add a `fitting`
  status. `load` hands typed arrays to a worker and spends nothing. The fit is a request, which puts
  its metrics on `partial` while Machine A stays `ready` and `running` stays an inflight count.
- **`fitEngine.ts` serialises `load` and `run` with a chain.** The FIT button posts both together, so
  do not trust message order. `stop` jumps the queue, or it would arrive after the fit it interrupts.
- **Progress is determinate.** Epochs, trees and rows are known before the fit starts. The route owns
  the `{ done, total }` counter. Do not use or change `model/progress.ts`, which counts bytes.
- **The engine throttles progress to ~20 posts a second.** `useModelWorker` sets React state on every
  `partial`, so a post per tree would re-render a hundred times in eight seconds.
- **Only FIT (slot 2) and PREDICT (the RUN transport) spend.** Choosing a sample, file, target,
  feature or hyperparameter fits nothing. "Pick a target and it fits" is the easiest way to break this.
- **The threshold slider re-derives and never refits.** It recomputes precision, recall and the
  confusion matrix on the main thread from held-out probabilities the fit already returned.
- **Fit every encoding on the training rows only:** the imputation mean, the standardiser's variance
  and the level tables. Fitting on the whole frame *raises* the held-out score, so the leak looks like
  a better page. `design.ts` takes the training indices explicitly.
- **Trees are TypeScript in a worker, with no GPU, and the page says why:** recursive splitting is
  branch-heavy and does not vectorise. The linear and MLP rungs reuse `webgpu/linearModel.ts`
  (softmax, cross-entropy and SGD loop) through its `MatmulFn` seam.
- **The engine reports the compute it *actually* used,** so a silent CPU fallback cannot make the
  page's sentence untrue.

## What the page must show

- **The MLP ships because it loses.** It is a genuine fit on the same split, and
  `just fe-e2e-tabular` asserts that it scores under boosting, because that claim is on screen.
- **Keep a sample that separates the families.** A sample every family gets right is satisfied by a
  page that fits one model and draws it four times. The real samples are near-separable, so
  `scripts/make-tabular-samples.mjs` generates one with an interaction no straight line expresses.
  Label it synthetic everywhere, and render every sample's licence.
- **Every accuracy carries its majority baseline inside `ClassificationMetrics`,** so the two can
  never come from different splits.
- **Permutation importance has two silent failures.** Restore each shuffled column, or every later
  column is measured on poisoned data. Give each column its own random stream, or the ranking moves
  when an unrelated feature is toggled off. Both still return a complete, plausible ranking.
- **Group importance by the *source* column, not the design column.** Shuffling one indicator of a
  one-hot column produces an impossible row.

## `/tabular-regression`

- **Same worker, engine, hook and ladder. Only the diagnostics differ:** residuals replace the
  confusion matrix, and an interval replaces the threshold. A diff of the two route files should
  show exactly that.
- **Ridge is a Cholesky *solve*, not an inverse.** `XᵀX` (`O(n·d²)`) and `Xᵀy` (`O(n·d)`) go to the
  GPU. The `d×d` factorisation takes microseconds and stays on the CPU. `λ > 0` makes `XᵀX + λI`
  positive definite, which is what makes the factorisation legitimate.
- **At `λ = 0` with two identical columns the factorisation cannot complete, and the page says so.**
  It adds a penalty to finish the fit. An inverse would return one of infinitely many coefficient
  vectors and look fine.
- **`transform.ts` owns the units.** A fit on `log1p(y)` has a smaller RMSE only because a logarithm is
  smaller. The comparable numbers are always back-transformed into the target's units, and the
  log-space ones are a separate labelled field.
- **`forwardTarget` refuses a target at or below −1.** Otherwise `NaN`s spread through every weight
  while the fit still "completes".
- **The log toggle spends, and the page says so before the click.** A fit on `log1p(y)` cannot be
  re-derived from a fit on `y`. Flipping it runs nothing, and the next FIT is a real second fit.
- **A band of the wrong width looks correct,** so the quantile route reports its measured held-out
  coverage, and `just fe-e2e-tabular` pins the 0.1–0.9 band to 0.6–0.95.
- **Sort the quantile lines per row.** They are fitted independently and can cross. Sorting changes no
  line's level, only the labels where they had crossed.
- **The residual plot is a main panel.** A good R² with a funnel-shaped residual plot is
  systematically worse at one end, and no scalar says so.
- **`REGRESSION_FAMILIES` is a separate list, not an `objective` flag.** A depth that suits a Gini
  split is not automatically right for variance reduction. Its defaults were measured on this page's
  samples. `/link-prediction` lost 0.19 of AUC to inherited hyperparameters.
