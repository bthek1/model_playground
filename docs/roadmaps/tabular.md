# Tabular Models in the Browser (WebGPU or CPU)

> The **Tabular** category of
> [`taskTaxonomy.ts`](../../frontend/src/components/layout/taskTaxonomy.ts): what runs client-side on
> the user's GPU or CPU. No Python server and no checkpoint. This file is the record. The rules are in
> [`modules/tabular.md`](../modules/tabular.md) and [`modules/forecast.md`](../modules/forecast.md).
> It began as issue [#7](https://github.com/bthek1/model_playground/issues/7).

| Roadmap section | Route | Status |
|---|---|---|
| Tabular Classification (§3.1) | [`/tabular-classification`](../../frontend/src/routes/tabular-classification.tsx) | **Shipped**: the four-family ladder, fitted in the tab ([#48](https://github.com/bthek1/model_playground/issues/48)) |
| Tabular Regression (§3.2) | [`/tabular-regression`](../../frontend/src/routes/tabular-regression.tsx) | **Shipped**: closed-form ridge, quantile bands, the log-transform trap ([#49](https://github.com/bthek1/model_playground/issues/49)) |
| Time Series Forecasting (§3.3) | [`/time-series-forecasting`](../../frontend/src/routes/time-series-forecasting.tsx) | **Shipped as baselines and backtesting**: the two foundation models have no ONNX export ([#50](https://github.com/bthek1/model_playground/issues/50)) |

**The category is complete as scoped: 3 of 3.**

There are almost no Hugging Face checkpoints here. The reference implementations are scikit-learn,
XGBoost, LightGBM and CatBoost, and the two neural models worth wanting have no ONNX export. But
tabular models are small enough to **train in the browser from scratch**, in seconds. So this category
produces training pages, and the user's CSV never leaves the device. That matters most for the data
people mind about: payroll, patients, sales.

---

## The feasibility bar this file is filtered by

1. **It runs client-side**, on WebGPU or on the CPU, whichever suits the maths. A row that needs a
   server does not qualify.
2. **Its cheapest usable checkpoint is under ~500 MB**, measured off the Hub. This category passes
   vacuously, because nothing is downloaded. §0 is the bar that replaces it.

---

## 0. The bar that actually applies: does the *fit* fit?

Synthetic data, 20 columns, two classes, fitted in Node with the **CPU-reference matmul**. The logistic
and MLP columns are therefore upper bounds. The trees never touch the GPU, so their columns are what a
browser sees.

| rows | binning | forest 60×d8 | boosting 120×d4 | boosting 120×d6 | logistic 30ep | MLP 40ep |
|---|---|---|---|---|---|---|
| 10 000 | 21 ms | 1.0 s | 1.7 s | **3.0 s** | 0.14 s | 1.8 s |
| 50 000 | 106 ms | 4.6 s | 7.7 s | **12.2 s** | 0.71 s | 9.2 s |
| 200 000 | 467 ms | 16.9 s | 31.4 s | **51.0 s** | 3.20 s | 38.0 s |

The conclusions are constants in [`tabular/limits.ts`](../../frontend/src/tabular/limits.ts):

1. **Nothing is cut.** Every family fits 10 000 rows in three seconds or less.
2. **`MAX_ROWS` is 50 000.** Boosting at depth 6 set it: 51 seconds at 200 000 rows is too long even
   with a progress bar and a Stop button.
3. **Boosting's depth is capped at 6.** Depth 6 costs 1.6× depth 4, and depth 8 would put the worst
   case over twenty seconds at the row cap. The forest's cap is 12, because a bagged tree is fitted
   once and not once per boosting round per class.

---

## 1. The core stack

No ML library and no Transformers.js: plain TypeScript for trees, WGSL for the linear models.

| Model | Implementation | Where the compute goes |
|---|---|---|
| Ridge / logistic regression | closed form or gradient descent | WGSL: a matmul and a reduction, through the `MatmulFn` seam |
| Decision tree / random forest | plain TypeScript, recursive splits | a Web Worker, with **no GPU involvement at all** |
| Gradient boosting | plain TypeScript over the tree above | a Web Worker, with a depth cap |

Both routes show the reason for the split beside the chosen family. Every tree node asks a different
question of a different subset of rows, which is the opposite of what a compute shader is for.

**Running a Python-fitted model is out of scope.** `skl2onnx` and `onnxmltools` cover scikit-learn and
the three boosters, `onnxruntime-web` is already a dependency, and such a model is well under a
megabyte. But it needs a Python step and an artefact to host, so it gets its own plan. So does the
inverse: exporting a model fitted on these pages.

---

## 2. The shape of a training page

The four-slot pattern holds, with LOAD relabelled as **FIT**:

```
SELECT   the model family and its hyperparameters
FIT      run training, with a live loss or a live tree count
RUN      the CSV, the target column, and a row to predict
OUTPUT   the metric, the confusion matrix or residual plot, the feature importances
```

- Machine A is unchanged and the fit is a `run`. The protocol rules are in
  [`modules/tabular.md`](../modules/tabular.md#the-fit).
- These pages use `ModelPage`. They do not claim the full-bleed exemption that
  [`/training`](../../frontend/src/routes/training.tsx) has in
  [`model-page-pattern.md`](../standards/model-page-pattern.md) §7.
- The confusion matrix and the residual plot are main panels, because the aggregate number hides the
  failure. Both go through the lazy
  [`EChart.tsx`](../../frontend/src/components/charts/EChart.tsx) wrapper.
- The CSV parse has [its own one-shot worker](../../frontend/src/tabular/parse.worker.ts). A
  ten-megabyte file parsed on the main thread freezes the tab for a second.

---

## 3. Task by task

### 3.1 Tabular Classification: shipped

Module: [`src/tabular/`](../../frontend/src/tabular/).

The user drops a CSV, picks a target and fits the ladder: **logistic regression** as the floor, a
**random forest** as the zero-tuning baseline, **gradient boosting** as the workhorse, and an **MLP**
that does not win. A threshold slider, permutation importance and the majority baseline sit in OUTPUT.
The default threshold of 0.5 is right only when a false positive and a false negative cost the same.

Three samples ship, each with its licence on screen:

- **Palmer penguins** (CC0): real missing values, a categorical column, near-separable.
- **UCI wine** (CC BY 4.0): the control, where everything does well.
- **Credit risk** (synthetic): the risk is an *interaction*. Leverage is dangerous on a low income and
  harmless on a high one, which no straight line can express.

Accuracy measured on the shipped page at seed 42:

| sample | majority baseline | logistic | forest | boosting | MLP |
|---|---|---|---|---|---|
| credit risk (synthetic) | 0.556 | 0.611 | **0.731** | 0.700 | 0.631 |
| penguins | 0.442 | **0.988** | 0.907 | 0.965 | 0.977 |
| wine | 0.400 | **1.000** | 0.889 | **1.000** | 0.978 |

The trees win where there is an interaction to find. The linear floor wins or ties where there is not.
The MLP never wins.

### 3.2 Tabular Regression: shipped

Same worker, engine, hook and ladder as §3.1. The rules behind each difference are in
[`modules/tabular.md`](../modules/tabular.md#tabular-regression).

- **Closed-form ridge.** The GPU builds `XᵀX` and `Xᵀy`, and a CPU Cholesky solves
  `(XᵀX + λI)w = Xᵀy`.
- **Quantile regression.** The interval is the output. It minimises the pinball loss, which differs from
  the squared loss by one line and shares the gradient loop. Measured coverage is shown beside the band.
- **The log-transform toggle.** Error metrics are not comparable between a fit on `log1p(target)` and one
  on the raw target, so [`transform.ts`](../../frontend/src/tabular/transform.ts) owns the units.
- **Residuals replace the confusion matrix:** predicted against actual, and a residual plot.
- **`REGRESSION_FAMILIES`** is its own list with its own measured defaults.

### 3.3 Time Series Forecasting: shipped, as baselines and backtesting

Module: [`src/forecast/`](../../frontend/src/forecast/). Rules:
[`modules/forecast.md`](../modules/forecast.md).

| Component | Browser | Notes |
|---|---|---|
| The baselines you have to beat | Yes | naive, seasonal naive, drift and mean are arithmetic |
| Backtesting | Yes | a loop over rolling splits, with no model |
| `google/timesfm-2.0-500m-pytorch` | No | **no ONNX weights in the repo** (checked 2026-09-25) |
| `ibm-granite/granite-timeseries-patchtst` | No | **no ONNX weights in the repo** (checked 2026-09-25) |

Both are a **missing export, not a size problem**. They fail
[`adding-a-task-page.md`](../guides/adding-a-task-page.md) §0 question 1, and quantization does not
help. The page still ships, because the baselines are the page.

The user pastes a series, the page draws the baselines, and a rolling-origin backtest shows **why a
single train/test split is not an evaluation**. On the airline sample, seasonal naive has a single-split
MAE of 47.8 against a window range of 12.6–53.1. That 4× swing is far larger than the difference between
the methods. A series with no regime change or strong seasonal amplitude would give a tight spread and
show nothing, so choose samples accordingly.

The page has three bands, because there is nothing to fit, and no worker.

To add a foundation forecaster, export PatchTST with `torch.onnx.export`, host the artefact and serve it
through `ModelCard.weights_url`. It is a small encoder. That needs a Python step, so it gets its own plan.

---

## 4. Feasibility summary

| Taxonomy task | In-browser? | How | Best backend | If not |
|---|---|---|---|---|
| **Tabular Classification** | Yes, train and infer | TypeScript trees in a Worker; WGSL for the linear and MLP rungs | CPU for trees, WebGPU for linear | - |
| **Tabular Regression** | Yes, train and infer | as above, plus a closed-form ridge in WGSL with a CPU Cholesky | CPU for trees, WebGPU for ridge | - |
| **Time Series Forecasting**, baselines and backtesting | Yes | plain arithmetic and a rolling loop | main thread is fine | - |
| **Time Series Forecasting**, TimesFM 2.0 / PatchTST | No | no ONNX export in either repo (checked 2026-09-25) | - | server API, or export it yourself |

---

## 5. Memory and performance notes

- **The dataset is the load, not the model.** A million-row CSV as JavaScript objects is hundreds of
  megabytes. The parsing rules are in [`modules/tabular.md`](../modules/tabular.md#data-and-parsing).
- **Say so on screen when rows are sampled.** The cap needs an explicit message.
- **There is nothing to dispose.** No GPU session outlives the fit, so the one-model-live rule does not
  apply. The GPU device is memoised and shared
  ([`webgpu/device.ts`](../../frontend/src/webgpu/device.ts)). Do not destroy it.

---

## 6. Reference

- **[`src/tabular/`](../../frontend/src/tabular/)**: the columnar dataset, CSV parser, design-matrix
  encoder, the tree, linear, MLP, ridge and quantile fitters, the metrics and the fit worker.
- **[`src/forecast/`](../../frontend/src/forecast/)**: the series parser, baselines, metrics and
  rolling-origin backtest.
- **[`src/webgpu/`](../../frontend/src/webgpu/)**: the WGSL shaders and `linearModel.ts`, which the linear
  and MLP rungs reuse. Read [`/training`](../../frontend/src/routes/training.tsx) and
  [`/tensor`](../../frontend/src/routes/tensor.tsx) first.
- **`just fe-e2e-tabular`** fits the ladder in a real browser, pinned above the majority baseline.
  **`just fe-e2e-forecast`** checks the window spread and a Worker count of zero. There is **no
  `fe-e2e-models` row**, because nothing on the Hub needs to resolve.
- **`node scripts/make-tabular-samples.mjs`** (from `frontend/`) rebuilds the bundled CSVs and prints
  their row counts.
- **Standards**: [`adding-a-task-page.md`](../guides/adding-a-task-page.md),
  [`model-page-pattern.md`](../standards/model-page-pattern.md) §7 and
  [`model-visualization.md`](../standards/model-visualization.md).
