# The system panel

A hideable right-hand panel that shows GPU, memory, CPU and storage while a model loads and runs, as
readouts plus two-minute sparklines. It is collapsed by default. The navbar button or `Alt+Shift+M`
toggles it. It samples **nothing** while it is shut.

Plan: [issue #25](https://github.com/bthek1/model_playground/issues/25).

---

## 1. The constraint that shaped it

**A web page cannot read OS-level CPU, GPU or RAM utilisation, or VRAM.** Browsers withhold them on
purpose, as fingerprinting surfaces and side-channels.

So the panel reports **load and capacity, never utilisation**, and each card has one line that says what
its number is. A measurement that cannot be made renders *its reason*, never a zero. "0 MB" in Firefox
would look like a working card on an idle tab. The type system enforces this:

```ts
type Metric<T> = { status: "ok"; value: T } | { status: "unavailable"; reason: string };
```

## 2. What is actually measured

| Card | Measures | Source | Notes |
|---|---|---|---|
| **GPU** | adapter identity, limits, features; bytes **we** allocated and have not released; last WGSL compute-pass duration | [`webgpu/capabilities.ts`](../../frontend/src/webgpu/capabilities.ts), [`webgpu/allocations.ts`](../../frontend/src/webgpu/allocations.ts), [`webgpu/timing.ts`](../../frontend/src/webgpu/timing.ts) | A ledger, not a probe. No VRAM figure exists. ORT's own GPU memory is invisible. |
| **Memory** | JS heap of **this page's realm**; device-memory class | `performance.memory`, `navigator.deviceMemory` | Chrome/Edge only. The weights live in workers, whose heaps are not readable from here. |
| **CPU** | inference-busy fraction; worst frame overrun per second; long-task count; logical cores | [`telemetry/activity.ts`](../../frontend/src/telemetry/activity.ts), rAF deltas, `PerformanceObserver('longtask')`, `navigator.hardwareConcurrency` | Responsiveness and app activity, not host load. |
| **Storage** | origin usage against quota; models in the cache; bytes/s of any download in flight | `navigator.storage.estimate()`, [`model/cache.ts`](../../frontend/src/model/cache.ts), [`model/progress.ts`](../../frontend/src/model/progress.ts) | The panel's most solid number: for this app the footprint *is* cached weights. |

### Per-browser availability

| | Chrome / Edge | Firefox | Safari |
|---|---|---|---|
| GPU identity + ledger | yes | yes (needs `dom.webgpu.enabled` on Linux/macOS) | yes (26+) |
| WGSL pass timing | where `timestamp-query` is advertised | usually absent | usually absent |
| Page heap (`performance.memory`) | yes | **no** | **no** |
| Device memory class | yes | **no** | **no** |
| Long tasks | yes | **no** | **no** |
| Busy fraction, lag | yes | yes | yes |
| Storage estimate | yes | yes | yes (refused in private mode) |

Firefox and Safari therefore show fewer numbers and more reasons, which is correct.

## 3. A monitor must not be the thing it measures

The sampling budget is an acceptance criterion.

- **Closed means off.** `useTelemetry(active)` runs no timer, observer or rAF chain unless the panel is
  open. The docked panel and the narrow-screen Sheet are mutually exclusive renders (`useMediaQuery`).
  Hiding one with CSS would mount two loops.
- **Hidden tab means off.** A background tab throttles timers and rAF, so its samples are false. The loop
  stops on `visibilitychange`.
- **One interval, 1 Hz.** The only per-frame work reads `requestAnimationFrame`'s timestamp, which *is*
  the lag measurement.
- **The expensive sampler runs rarely.** Counting cached models walks every Cache Storage key, so it runs
  on the first tick and then every `STORAGE_EVERY_TICKS` (10).
- **A slow tick is skipped, not queued.** A queue would report a machine several seconds stale.
- **Samples are not application state.** They live in fixed-capacity ring buffers
  ([`telemetry/series.ts`](../../frontend/src/telemetry/series.ts)) behind refs, with one `setState` per
  tick. Zustand would re-render the app, and TanStack Query is for server state.
- **Closing clears the history.** A line drawn across a ten-minute gap would claim continuity.

Sparklines are inline SVG ([`model-visualization.md`](../standards/model-visualization.md) §5), with
`var(--chart-N)` used directly and no `echarts` chunk.

## 4. Two things the panel cannot observe, and who tells it

**An inference and a download's byte total are invisible outside the hook that started them.**
[`model/useModelWorker.ts`](../../frontend/src/model/useModelWorker.ts) already tracks both, so it reports
its in-flight *count* and download bytes to
[`telemetry/activity.ts`](../../frontend/src/telemetry/activity.ts), and the panel reads them there. Both
reports reset on unmount, so a route left mid-run cannot leave the panel busy forever.

- **Do not put telemetry on the worker envelope.** `ModelRequest`/`ModelResponse` carries tasks. Every
  model worker would implement a variant that serves one panel.
- **Do not use `PerformanceObserver('resource')` for download rate.** The Hub's responses are cross-origin
  without `Timing-Allow-Origin`, so the transfer size reads **zero**.

## 5. GPU bytes across realms

Every WGSL kernel runs in [`webgpu/worker.ts`](../../frontend/src/webgpu/worker.ts), with its own
`GPUDevice` and module instances. A counter on the page would read zero through a whole training run. The
only main-thread allocation is `PointRenderer`'s. So each realm keeps a ledger and the page adds them up:

![Each GPU worker sends its byte ledger to the page over a MessagePort, once a second while the panel is watching.](../diagrams/gpu-ledger.svg)

- **`createWebGPUWorker()` hands over a `MessagePort`.** A `BroadcastChannel` is origin-wide and would add
  a *second tab's* allocations to this page's total.
- **The port is also the liveness signal.** `terminate()` sends no message, so a silent worker is dropped
  after `STALE_MS`.
- **Nothing is published unless the panel is watching** (`watchAllocations(true)` on open, `false` on
  close).
- **Free buffers with `releaseBuffer(buffer)`, not `buffer.destroy()`.** The ledger remembers each
  buffer's size from creation.
- Aggregated `peakBytes` is a **sum of per-realm peaks**, so it is an upper bound.

`webgpu/device.ts` requests the optional `timestamp-query` feature only when the adapter advertises it, and
falls back to a bare `requestDevice()` if that is refused. Losing the device would break every kernel. It
times **our** WGSL passes only. ONNX Runtime's passes are opaque to us.

## 6. Layout

The panel is a **sibling of `<main>`**, never inside it. A route's grid
([`model-page-pattern.md`](../standards/model-page-pattern.md) §4) uses viewport breakpoints, so a wrapper
would compute its columns against the wrong width.

It is a docked `aside` at `lg` and up, and a right-side Sheet below that. A 20rem panel would squeeze a
tablet-width workbench until OUTPUT falls below the fold.

## 7. Out of scope, on purpose

- **Product analytics is not telemetry.** The panel sends nothing anywhere, and nothing it samples is an
  analytics property. It only hosts the *Anonymous usage analytics* opt-out switch (#60), in a build with a
  PostHog key. See [analytics.md](./analytics.md).
- **`measureUserAgentSpecificMemory()`** is the accurate cross-realm memory answer. It needs **cross-origin
  isolation** (COOP/COEP), which changes how the Hugging Face CDN fetches and how ORT threads. It needs
  its own plan.
- **Host-level utilisation** needs something outside the browser (a native helper or a backend agent). It
  also needs its own plan.

## 8. Testing

- **Unit:** the ring buffer; every sampler with its API present, absent and throwing; the busy/download
  bridge; the ledger and its port protocol; `timestamp-query` readback, including a failed one; the loop's
  start/stop/skip under fake timers; each card in both states.
- **E2E** ([`e2e/specs/telemetry.spec.ts`](../../frontend/e2e/specs/telemetry.spec.ts)): the geometry (four
  slots intact, output above the fold, no horizontal overflow, overlay on a narrow screen), and that
  closing the panel **stops** the sampling. `data-tick` on the panel body makes that observable.
- **Manual, still outstanding:** a real GPU. `requiredFeatures: ["timestamp-query"]`, `resolveQuerySet` and
  the cross-realm byte totals are covered only by unit tests with fake devices. Run a training run on
  `/training` with the panel open. Buffer bytes should rise and fall per step, and "Last WGSL pass" should
  show a sub-millisecond figure where the adapter advertises `timestamp-query`.
