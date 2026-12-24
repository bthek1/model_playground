# Forecasting (`src/forecast/`)

Route: `/time-series-forecasting`. The last section holds test traps shared with the tabular pages.

The page has **no model, no download and no worker**, each by decision. The scope, the measured
spread and the missing exports are in
[`docs/roadmaps/tabular.md`](../roadmaps/tabular.md) §3.3.

## Page shape

- **Do not add a worker.** The whole page is O(points × windows) on a few thousand points. A refactor
  could add one unnoticed, so the E2E spec **counts `Worker` constructions** and the unit test stubs
  the constructor.
- **Three bands, and the page explains the missing one where it would have been.** There is nothing
  to fit, and `DeviceStatus` would be wrong because the page raises no GPU question. A test asserts
  that `slot-4` is not rendered. See
  [`model-page-pattern.md`](../standards/model-page-pattern.md) §7.
- **The page must say it has no learned model.** The note sits in OUTPUT's **empty state**, so it is
  read before a forecast exists. A test pins the copy.
- **The two foundation forecasters are missing an *export*, not too large.** Quantization does not
  help. Neither publishes ONNX weights (checked 2026-09-25).

## Backtest

- **Use a rolling origin, never k-fold.** Shuffled folds train on the future, and the metric
  *improves*, so the leak looks like progress. `noLeakage()` checks every window of every mode.
- **Take the single-split number and the spread from one backtest call.** Two calls could differ in
  season, horizon or method, and the page would blame the splitting. Show both, because the gap
  between them is the lesson.
- **Assert that the spread is wide (`max > 1.5 × min`), not that it straddles the single split.** The
  last rolling origin *is* the single split, so straddling is trivially true. A backtest that reused
  one split for every window would fail the width check in `just fe-e2e-forecast`.

## Baselines and series

- **The season length is a control, never detected.** A wrong guess gives a confident forecast that
  is off by a phase, with no symptom.
- **Report gaps and irregular spacing. Do not interpolate.** A filled gap shifts a seasonal forecast
  by a phase, and the error is then blamed on the method.
- **Drift is `(last − first)/(n − 1)`, not the regression slope.** The two agree exactly on a straight
  line, so a wrong version survives a check on one. `regressionSlope` is exported *only* so a test can
  assert drift is not it.
- **The implied frequency is the *modal* step.** One long gap drags a mean. On a short series it drags
  a median too: diffs of `[1 month, 2 months]` have the gap as their upper median, and the page would
  report the regular interval as the anomaly.

## Metrics

- **MASE divides by the *in-sample* naive error at the chosen season** (`naiveScale`, one step at a
  season of 1). Scaling by the test window, or using a season of 1 where the metric should be seasonal,
  still gives a small number near 1.
- **At a season of 1, MASE of 1.0 is break-even only at a horizon of 1.** On the bundled random walk a
  naive forecast measures ~1.0 at one step, 1.8 at four and ~3.0 at fourteen, with nothing wrong. The
  page's note depends on the horizon, and a test asserts that the ratio grows.
- **MAPE is `null` when any actual is zero.** It is not `Infinity`, and not an average over the
  non-zero rows, which would describe a different test set from every other metric.

## Test traps shared with the tabular pages

- **A fitting page swaps three standard checks.** "Nothing downloads on mount" becomes nothing *fits*
  on mount: no `autoLoad` argument, and neither `load` nor `fit` called. "Choosing an input runs
  nothing" covers a dataset, target, feature or hyperparameter. In place of the cached-weights case,
  spy on `fetch`, `indexedDB.open` and `Storage.setItem` across a real fit.
- **Also assert that defaults are swapped with the family, not inherited.**
- **To assert "no worker", stub `globalThis.Worker`** in the unit test, and count constructions in an
  init script in the spec. happy-dom ships no `Worker`, so `vi.spyOn(globalThis, "Worker")` throws
  "property is not defined".
- **Assert a chart's option object, never its pixels.** Mock the lazy `EChart` wrapper and check what
  encodes a decision: series order, colour by sign, a forecast drawn only over the held-out region, a
  thinned cloud. ECharts draws a horizontal category axis bottom-up, so "most important at the top"
  means *ascending* data.
- **Mock `getCSSVar` to echo its token name.** happy-dom resolves no CSS custom properties, so every
  colour is `""` and "positive and negative differ" cannot be asserted.
- **`<caption>` is a table's accessible *name*.** Use `toHaveAccessibleName`, not
  `toHaveAccessibleDescription`.
- **Do not build `new RegExp(someCatalogueString)`.** Licence strings contain brackets, so
  "CC0 1.0 (public domain…)" becomes a capture group and matches nothing. Match `textContent` with a
  predicate.
- **Two renders in one test need an explicit `cleanup()`.** Both stay in the DOM and `getByTestId`
  fails with "found multiple". `render(<div />)` does not unmount the first.
