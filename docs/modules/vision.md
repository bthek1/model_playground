# Vision (`src/vision/`)

The engine and size rules shared with audio are in [`audio.md`](audio.md). Roadmap: [`docs/roadmaps/vision.md`](../roadmaps/vision.md).

The second modality on the Transformers.js path, and the same shape as `src/audio/`:
one generic worker for every discriminative task (`vision.worker.ts` — the task travels in the
`load` message), a pure `engine.ts` that owes the same three behaviours, and thin task hooks over
`useVisionPipeline`. Shipped: `/image-classification`, `/depth`, `/object-detection`,
`/segmentation`, `/zero-shot-image-classification`, `/zero-shot-object-detection`,
`/image-features`, `/mask-generation`, `/pose`, `/video-classification`,
`/background-removal`, `/super-resolution`, `/image-to-3d`.
Six more stay on a server, with a reason per task ([`docs/roadmaps/vision.md`](../roadmaps/vision.md)
§3.12); `/image-to-text` shipped and was **cut for size** (§3.9).

- **The last three cover *part* of a slug, and each page says which part.**
  `/super-resolution` is the `image-to-image` slug's single-pass half (editing is
  diffusion); `/image-to-3d` is `image-to-3d`'s depth-to-cloud half (reconstruction is
  SD-derived). A route that quietly answers a smaller question than its name promises is
  the failure mode; the header sentence is the fix, and a test asserts it.
- **`/background-removal` added a taxonomy row the Hub does not have** (Transformers.js
  invented the `background-removal` pipeline), taking Computer Vision from 19 rows to 20.
  It is also the only route whose blocking question was a **licence**: `briaai/RMBG-1.4`
  is Creative Commons **non-commercial** in an MIT repo, so Apache-2.0 `Xenova/modnet` is
  the default and RMBG is offered with the restriction rendered beside the choice
  (`components/vision/LicenceNote.tsx`). Read the model card before writing the catalogue
  entry — it is the one thing that can invalidate a finished route.
- **Never threshold a matte.** `vision/matte.ts` blends (`src*a + bg*(1-a)`) and the PNG
  keeps its alpha; a hard threshold turns a matting model into a segmenter with extra
  steps and cannot be undone downstream. Two traps behind it: the segmentation pipeline
  takes an **argmax** branch whenever the processor exposes a `post_process_*_segmentation`
  method (both entries publish a plain `ImageFeatureExtractor`, so they escape it —
  check a third one's `preprocessor_config.json`), and **MODNet is a *portrait* matting
  model** that returns a near-empty matte rather than an error on anything else, which is
  why `PORTRAIT_SAMPLES` exists and is listed first.
- **Tiling is `/super-resolution`'s whole correctness surface**, and it fails silently.
  `vision/tile.ts` is pure so it can be pinned: normalising by *accumulated weight* makes
  the identity round-trip exact, the `+0.5` in the feather stops a zero-weight seam
  painting a black line, and only the top-left `scale x tile` region of a patch is read
  because `Swin2SRImageProcessor` pads up to a multiple of 8 and a padded patch would drift
  every later tile. A mis-assembled upscale is perfectly sharp — `just fe-e2e-superres`
  scores it by PSNR against a ground truth the spec builds itself (crop a sample, halve it
  in the page, upload the buffer). That spec turned the WASM precision pin from a
  precaution into a **measurement**: at q8 Swin2SR scores 27.39 dB against bicubic's 27.55
  — *worse than not running it* — while fp32 scores 27.80, so `dtypes: { wasm: "fp32" }`
  stays. It also caught `MS_PER_TILE` being out by a factor of ten. **Say whether a dtype
  pin is a measurement or a precaution**; only one of them is evidence.
- **`/image-to-3d` is the one page where both runtimes appear, and they still do not mix.**
  Inference is `src/vision/`, the unprojection is pure arithmetic (`vision/pointCloud.ts`),
  the render pass is hand-written WGSL in `src/webgpu/` (`pointRenderer.ts` +
  `shaders/points.wgsl` — the repo's first *render* pipeline). They meet in the route as a
  `Float32Array`; neither module imports the other. Three things it settled: **inverse
  depth means a big value is *near***, so distance is its reciprocal and getting it
  backwards turns the scene inside out while still looking like a point cloud; **bounds
  must be read back out of the float32 buffer**, not from the doubles that wrote them;
  and WebGPU's `point-list` is always one pixel, so points are **instanced quads** with
  depth testing. The vertex buffer is written once per inference, the camera uniform once
  per frame. The focal length is an **assumption** — relative depth carries no intrinsics —
  and the page says so beside the slider.

- **Three vision tasks own an engine instead of riding the generic worker**, and the criterion is
  always the same one: it is not a plain `pipeline()` call. `vision/zeroshot/` (split towers, to
  cache label embeddings), `vision/sam/` (two graphs — encode once, decode many) and
  `vision/pose/` (two models live at once). Everything else is a thin hook over
  `useVisionPipeline`. `vision/caption/` was a fourth — the `image-to-text` pipeline cannot load
  Florence-2 at all — and went with its route.
- **`/pose` is the single deliberate exception to "one model live at a time."** Top-down pose is a
  detector plus a pose model and neither half is useful alone, so a catalogue entry names both and
  quotes the **combined** download. Two consequences that bit: `model/progress.ts` had to be keyed
  on **repo + file** (both checkpoints publish an `onnx/model_fp16.onnx`, and the second was
  overwriting the first's entry, so the bar hit 100% halfway through), and both models are disposed
  with `Promise.allSettled` so a detector whose teardown throws does not skip the larger one.
- **`VisionModel.backends` is now enforced, not merely declared.** `model/useBackendProbe.ts`
  answers "what would this load on" before anything downloads and `ModelPicker` disables a model the
  machine cannot run, with the reason on the row. A `null` probe gates nothing — treating the
  undecided state as WASM greys out every WebGPU model for a frame on each page load.
- **`VisionModel.graphs` names the ONNX files an entry actually downloads** (default `["model"]`).
  CLIP as a feature extractor loads `vision_model.onnx`; SAM ships two graphs; the VLM entries ship
  three. `just fe-e2e-models` checks *those* files for the dtype each backend asks for — hard-coded
  to `model.onnx` it would look at the wrong file and pass.
- **Two coordinate round-trips are the whole correctness surface of their pages, and both fail
  silently.** SAM: a click is in CSS pixels and the canvas is sized to the source, so `OverlayCanvas`'s
  `onPick` owns the conversion — a mis-mapped point still returns a plausible mask. Pose:
  `post_process_pose_estimation` scales the heatmap peak by the box's *size* and never adds its
  *origin*, so `vision/pose/pose.ts` does — otherwise the skeleton floats beside the person. Both
  `@slow` specs assert geometry (a mask **coverage band**, the nose **above** the ankles), because
  no count-based assertion can catch either.
- **`/video-classification` is a frame-level baseline and says so as a correctness requirement**,
  not as decoration: no real video transformer has an ONNX export, the page states the limitation
  next to the result, and an E2E spec asserts the copy.

- **`/zero-shot-image-classification` is the one vision route that does not use a pipeline.**
  `src/vision/zeroshot/` drives the CLIP/SigLIP text and vision towers separately so the label
  embeddings are encoded **once and reused** across frames — the pipeline re-encodes them every call,
  which on a live feed is ~40% of the work redone to produce identical numbers. That is the documented
  criterion for owning an engine (not a plain `pipeline()` call), same as `audio/enhance/` and
  `audio/vad/`. The cache holds several prompt sets (`TEXT_CACHE_LIMIT`), because the page compares two
  templates and a single entry would thrash; it is cleared on a checkpoint change.
  - **Splitting the towers means owning the model's last three steps** — normalise, scale,
    softmax/sigmoid — in `zeroshot/scoring.ts`. `scale` is `exp(logit_scale)`, `bias` is `logit_bias`,
    both **read out of the published weights** (CLIP 100.000006; SigLIP 117.330795 / -12.932437;
    SigLIP2 112.668907 / -16.771725). **A wrong scale fails silently**: scores stay in [0, 1] and the
    ranking is unchanged, so only comparing numbers against the full graph catches it —
    `just fe-e2e-zeroshot`. That spec also *recovers* the scale from the reference model's own
    probabilities (a softmax is shift-invariant, so `ln p_i − ln p_j = scale·(cos_i − cos_j)`),
    which is what pins the constant rather than merely bounding the error.
  - **The parity check must run at fp32.** `model.onnx` and `text_model.onnx`/`vision_model.onnx`
    are *separately quantized* exports, so at q8 the two paths' embeddings differ and a scale-100
    softmax magnifies that into a ~0.07 probability gap — measured. At fp32 they agree to six
    decimals. The route itself still runs q8 on WASM, so its numbers do not match a q8 pipeline
    run; both are valid quantizations and the ranking is unaffected.
  - **The pipeline applies its own `hypothesis_template` (`"This is a photo of {}"`) by default.**
    Any path that templates its own prompts must pass `hypothesis_template: "{}"`, or it silently
    compares two templates that are neither of the ones on screen. Store labels as bare nouns (`cat`,
    not `a cat`) so a template composes correctly.
- **The shared page pieces already exist — reuse them, never re-copy.** `hooks/useImagePick.ts` (file
  / drop / sample decoding, and the one-object-URL-at-a-time rule), `hooks/useCameraFrames.ts` (open
  → grab → `downscale` → exactly one frame in flight), `components/vision/ImageSourcePanel.tsx` (the
  RUN slot's input surface) and `components/vision/OverlayCanvas.tsx` (a canvas at source resolution,
  painted by a callback). `ImageSourcePanel` renders the **input** only — an overlay is a result, and
  results belong in OUTPUT, or the two slots collapse into one.
- **A threshold, an opacity slider or a class toggle re-derives; it never re-runs.** Detection asks
  the model once at a low floor and filters what came back; segmentation keeps the masks rather than
  a finished canvas. Same pure-derivation trick `/vad` uses for its threshold.
- **`percentage: false` is pinned in `useObjectDetector`**, and `scaleDetections` maps boxes from the
  downscaled inference frame back onto the source. Getting either wrong looks like a mediocre
  detector rather than a bug.

- **A `RawImage` does not survive `postMessage`.** It is a class instance, so the clone arrives with
  no methods and the pipeline rejects it. Send `toPayload(image)` (pixels + `{width,height,channels}`)
  and rebuild with `fromPayload` in the worker. `toPayload` **copies by default** — the page is
  usually still displaying what it just sent, and transferring the buffer blanks the preview. Pass
  `{ copy: false }` only for a spent webcam frame.
- **Nor does a `Tensor`, and that one throws.** Its `data`/`dims` are prototype *getters* over an
  internal ORT tensor, so structured clone refuses it: `#<_Tensor> could not be cloned`. Every result
  goes through `toCloneable` (`vision/serialize.ts`) before the engine posts it. Depth estimation is
  the task that hits it, and **only a real model load surfaces it** — the unit suite mocks the worker
  away and a mocked E2E run never loads weights.
- **Never resize or normalise for the model.** `AutoProcessor` reads the model's own
  `preprocessor_config.json`; that file *is* the input contract. `downscale()` caps the *source*
  resolution (resolution is the throttle — 1280x720 costs ~4x 640x480) and is not preprocessing.
- **A quantized export can be wrong rather than merely worse.** `onnx-community/mobilenetv4_conv_small`
  at q8 labels a tiger "sidewinder, horned rattlesnake" (44%); at fp32 it says "tiger" (62%).
  Depthwise-separable convs are the classic int8 casualty. A catalogue entry pins precision per
  backend with `dtypes` (e.g. `{ wasm: "fp32" }`) and then owes **measured** `bytes`. Only a real
  inference catches this: assert a known label on a known image in the `@slow` spec
  (`just fe-e2e-vision`), never "five rows appeared".
- **Check the files, not just the repo.** `just fe-e2e-models` verifies every catalogue id resolves
  *and* that each vision entry publishes the dtype its backend asks for — a repo with only an fp32
  `model.onnx` resolves fine on the API and 404s at load.
- **Never queue frames.** `useLiveFrames` grabs the next frame only once the previous result is back;
  a rAF loop that posts every frame drifts seconds behind. `useCamera` owns camera teardown — a
  leaked `MediaStream` leaves the webcam light on.
- **Normalise a single-channel map before painting it** (`drawHeatmap`): relative depth is on an
  arbitrary scale, and without it the canvas is uniformly black or white. Say so in the UI too — the
  values are not metres — and read the ramp's direction from the catalogue entry rather than
  hard-coding it: Depth Anything emits inverse depth (big = near), while a metric model emits
  metres (big = far). `DepthModel.metric` is that seam, and it is currently unset by every
  entry because Depth Pro was cut at 1009 MB — the seam stays so a metric model can plug in.
