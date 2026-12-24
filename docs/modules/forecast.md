# Forecasting (`src/forecast/`)

Route: `/time-series-forecasting`. Its last bullets are test traps shared with the tabular pages.

The one route in the app with **no model, no download and no worker**, and each of those is
a decision rather than an omission. See [`docs/roadmaps/tabular.md`](../roadmaps/tabular.md) §3.3.

- **Both foundation forecasters are unavailable, and it is a missing *export*.** Neither
  `google/timesfm-2.0-500m-pytorch` nor `ibm-granite/granite-timeseries-patchtst` publishes ONNX
  weights (re-checked 2026-09-25 — the check is one API call each and a plan that says "checked"
  about someone else's repo owes a date). No amount of quantization reaches that, so it is
  `adding-a-task-page.md` §0 **question 1** the row fails, not question 2. It does not stop the
  page, because the baselines *are* the page.
- **There is no worker, and the page asserts that it still has none.** Naive is `last`, seasonal
  naive is `last season`, drift is a straight line through the first and last points, and a
  rolling backtest is a loop over slices — the whole page is O(points × windows) on a few
  thousand points. Wrapping that in a worker to look consistent would add a protocol, a mock and
  an asynchronous boundary with nothing to put across it. "No worker" is invisible when a
  refactor undoes it, so the E2E spec **counts `Worker` constructions** and the unit test stubs
  the constructor.
- **Three bands, and the fourth is explained where it would have been.** FIT is absent — nothing
  to download, nothing to fit — and `DeviceStatus` would be wrong too, since the page raises no
  GPU question. An unexplained gap reads as an oversight, and here the absence is the category's
  point. `slot-4` genuinely is not rendered and a test asserts it; model-page-pattern §7 carries
  the row, because four bands is the default precisely so that three is a decision someone wrote
  down.
- **The backtest must be rolling-origin, never k-fold, and the leakage fails *upward*.** Shuffled
  cross-validation on a time series trains on the future and scores the past — the
  `/link-prediction` lesson in its oldest form — and the metric *improves*. `noLeakage()` is a
  function rather than a comment, and the most valuable test in the module calls it on every
  window of every mode.
- **One split's number is shown next to the distribution of numbers**, and both come out of **one**
  backtest call. Two calls could differ in the season, the horizon or the method, and the gap the
  page draws would be attributed to the splitting. A page that showed only the spread would be
  correct and would not make the point; one that showed only the single number would be every
  other forecasting tutorial.
- **The single split *is* one of the windows** — the last rolling origin is the notebook split —
  so "the spread straddles it" is trivially true and useless as an assertion. `just
  fe-e2e-forecast` asserts the spread is **wide** (`max > 1.5 × min`), which is exactly what a
  backtest reusing one split's numbers for every window would fail. Measured on the airline
  sample: single 47.8 against a window range of 12.6–53.1.
- **MASE is the column to read, and its denominator is where it goes wrong.** It divides by the
  **in-sample** naive error, so 1.0 means "no better than repeating the last value". Scaled by the
  test window instead, or with a season of 1 where the metric is meant to be seasonal, it is still
  a small number near 1 and nothing looks broken. MAPE returns **null**, not `Infinity` and not an
  average over the non-zero rows — that average describes a different test set from every other
  number in the object.
- **The season length is a control, never detected.** Guessing the period and being wrong produces
  a confident, plausible forecast off by a phase, with no symptom. Same reason **gaps and irregular
  spacing are reported rather than interpolated**: a filled gap gives a seasonal forecast off by a
  phase and the error is then blamed on the method.
- **Drift is the mean per-step change, `(last − first)/(n − 1)`, not the regression slope.** The two
  agree exactly on a straight line — which is the series everyone checks a drift forecast against —
  so the wrong one survives review. `regressionSlope` is exported *only* so a test can assert drift
  is not it.
- **The implied frequency is the *modal* step.** A mean is dragged by one long gap; so is a median
  on a short series, where three monthly points with one month missing give diffs
  `[1 month, 2 months]` whose upper median is the gap itself — and the page then reports the
  regular interval as the anomaly.
- **The honesty note is a correctness requirement**, the third of its kind after
  `/video-classification`'s frame-level disclaimer and `/question-answering`'s cannot-abstain note:
  the page says it has no learned model, in OUTPUT's **empty state** so it is read before a forecast
  exists, and a test pins the copy.

- **A fitting page's test list is the standard one with three substitutions.** "Nothing
  downloads on mount" becomes **nothing fits on mount** (no `autoLoad` argument *and* neither
  `load` nor `fit` called); "choosing an input runs nothing" becomes **choosing a dataset, a
  target, a feature or a hyperparameter fits nothing**; and the cached-weights case has no
  analogue, so what replaces it is stronger — **spy on `fetch`, `indexedDB.open` and
  `Storage.setItem` across a real fit**, because the privacy claim is a behaviour and gets an
  assertion rather than a sentence. Plus one addition: assert the defaults are **swapped with
  the family**, not inherited.
- **A page with no worker owes an assertion that it still has none.** Stub `globalThis.Worker`
  in the unit test and count constructions in an init script in the spec. happy-dom ships no
  `Worker` at all, so the stub is what makes the assertion reachable *and* proves a hook
  reaching for one would have found something — `vi.spyOn(globalThis, "Worker")` throws
  "property is not defined" instead.
- **Assert a chart's option object, never its pixels.** Mock the lazy `EChart` wrapper, capture
  what it was handed, and check the parts that encode a decision: series order (ECharts draws a
  horizontal category axis bottom-up, so "most important at the top" means *ascending* data),
  colour by sign, whether a forecast is drawn only across the held-out region, whether a big
  cloud was thinned. **Mock `getCSSVar` to echo its token name** too — happy-dom resolves no CSS
  custom properties, so every colour comes back `""` and "positive and negative differ" is
  unassertable.
- **`<caption>` is a table's accessible *name*, not its description.** `toHaveAccessibleDescription`
  on a `<table>` whose only annotation is a caption fails; `toHaveAccessibleName` is the query.
- **`new RegExp(someCatalogueString)` is a trap in a catalogue test.** Licence strings contain
  brackets, so "CC0 1.0 (public domain…)" becomes a capture group and matches nothing. Match with
  a predicate against `textContent` instead.
- **Two renders in one test need an explicit `cleanup()`.** Rendering a second instance to compare
  two prop sets leaves both in the DOM, and the next `getByTestId` fails with "found multiple" —
  a failure that has nothing to do with what the test is about. `render(<div />)` does not unmount
  the first one.
- **MASE near 1.0 is a *one-step* property, and reading it otherwise is the mistake available on
  `/time-series-forecasting`.** The denominator is the in-sample **one-step** naive error by
  definition, so a multi-step forecast is scored against a one-step benchmark: on the bundled
  random walk a naive forecast measures ~1.0 one step out, 1.8 at four and ~3.0 at fourteen, with
  nothing wrong. The page's note is therefore **horizon-aware** — at 1 it says 1.0 is break-even,
  beyond it says 1.0 is not and to compare the methods against each other — and a test measures
  the ratio at three horizons and asserts it grows. When a number looks wrong, check whether the
  copy explaining it is what is wrong.
