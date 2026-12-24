# Vision (`src/vision/`)

Rules for the vision module. The engine and size rules shared with audio are in
[`audio.md`](audio.md). Models, sizes and what each route settled are in the
[roadmap](../roadmaps/vision.md).

The module has the same shape as `src/audio/`: one generic worker for every plain `pipeline()` task
(`vision.worker.ts`, with the task in the `load` message), a pure `engine.ts`, and thin task hooks
over `useVisionPipeline`. Shipped: `/image-classification`, `/depth`, `/object-detection`,
`/segmentation`, `/zero-shot-image-classification`, `/zero-shot-object-detection`,
`/image-features`, `/mask-generation`, `/pose`, `/video-classification`, `/background-removal`,
`/super-resolution`, `/image-to-3d`. Six tasks stay on a server
([§3.12](../roadmaps/vision.md#312-the-tasks-that-stay-on-a-server)). `/image-to-text` shipped and
was cut for size (§3.9).

## Worker transport

- **A `RawImage` does not survive `postMessage`.** The clone has no methods, and the pipeline
  rejects it. Send `toPayload(image)` (pixels plus `{width, height, channels}`) and rebuild it with
  `fromPayload` in the worker.
- **`toPayload` copies by default.** The page usually still shows the image, and a transferred
  buffer blanks the preview. Pass `{ copy: false }` only for a spent webcam frame.
- **A `Tensor` throws: `#<_Tensor> could not be cloned`.** Its `data` and `dims` are prototype
  getters over an internal ORT tensor. The engine passes every result through `toCloneable`
  (`model/serialize.ts`). Depth estimation hits this, and only a real model load surfaces it.

## Images, frames and canvases

- **Never resize or normalise for the model.** `AutoProcessor` reads the model's own
  `preprocessor_config.json`, and that file is the input contract. A hand-written version runs and is
  quietly wrong.
- **`downscale()` caps the source resolution only.** It is not preprocessing. Resolution is the
  throttle: 1280x720 costs about 4x 640x480.
- **Never queue frames.** `useLiveFrames` grabs a frame only once the previous result is back. A
  `requestAnimationFrame` loop that posts every frame drifts seconds behind.
- **`useCamera` owns the teardown.** A leaked `MediaStream` leaves the webcam light on.
- **Normalise a single-channel map before you paint it** (`drawHeatmap`). Relative depth has an
  arbitrary scale, so a raw map is uniformly black or white. Tell the user the values are not metres.
- **Read the depth ramp's direction from `DepthModel.metric`.** Depth Anything emits inverse depth
  (big is near). A metric model emits metres (big is far). No entry sets `metric` now, because Depth
  Pro was cut at 1009 MB. The field stays so that a metric model can plug in.
- **Reuse the shared page pieces.** Do not copy them.
  - `hooks/useImagePick.ts`: file, drop and sample decoding, with one object URL alive at a time.
  - `hooks/useCameraFrames.ts`: open, grab, `downscale`, then one frame in flight. It drops the first
    frames, which have no dimensions and would give a 0x0 canvas.
  - `components/vision/ImageSourcePanel.tsx`: the RUN slot's input surface.
  - `components/vision/OverlayCanvas.tsx`: a canvas at source resolution, painted by a callback.
- **`ImageSourcePanel` renders the input only.** An overlay is a result, so it goes in OUTPUT.
- **Picking is not running.** `useImagePick` has no "on picked" callback. Do not add one: thirteen
  routes once ran an inference per sample click through it. The input sources are not gated on
  `ready`.

## Catalogue entries

- **A quantized export can be wrong, not only worse.** `mobilenetv4_conv_small` at q8 labels a tiger
  "sidewinder, horned rattlesnake" (44%). At fp32 it says "tiger" (62%). Depthwise-separable
  convolutions are the classic int8 casualty.
- **Pin precision per backend with `dtypes`**, for example `{ wasm: "fp32" }`. The entry then owes
  measured `bytes`. Say whether the pin is a measurement or a precaution.
- **`VisionModel.graphs` names the ONNX files an entry downloads** (default `["model"]`). CLIP as a
  feature extractor loads `vision_model.onnx`, SAM ships two graphs and the VLMs ship three.
- **Check the files, not only the repo.** `just fe-e2e-models` checks each entry's graphs for the
  dtype each backend asks for. A repo with only an fp32 `model.onnx` resolves on the API and 404s at
  load.
- **`VisionModel.backends` is enforced.** `model/useBackendProbe.ts` answers before any download, and
  `ModelPicker` disables a row the machine cannot run and gives the reason. A `null` probe gates
  nothing, or every WebGPU row would grey out for a frame on each page load.
- **Read the model card's licence first.** It can invalidate a finished route.
- **A `@slow` spec asserts a known answer on a known image** (`just fe-e2e-vision`), never "five rows
  appeared".

## Engines and models in memory

- **A task owns an engine only when it is not a plain `pipeline()` call.** Three do:
  `vision/zeroshot/` (split towers), `vision/sam/` (two graphs) and `vision/pose/` (two models).
- **`/pose` is the one engine that holds two models live.** A detector and a pose model are useless
  apart, so one catalogue entry names both and quotes the combined download.
- **`model/progress.ts` is keyed on repo and file.** Both pose checkpoints publish
  `onnx/model_fp16.onnx`. Keyed on the file alone, the bar reached 100% halfway through.
- **The pose engine disposes both with `Promise.allSettled`.** A detector whose teardown throws must
  not skip the larger pose model.

## Controls that re-derive and controls that re-run

- **A control that changes the view never re-runs the model.** This covers detection's threshold,
  segmentation's opacity and class toggles, `/image-features` pooling, the video pooling window, the
  matte view and backdrop, and `/image-to-3d`'s focal length and density. Tests assert that `run` was
  not called again.
- **Detection asks the model once at a low floor and filters the result.** The floor is
  `MODEL_THRESHOLD`: 0.05 for `/object-detection`, 0.02 for `/zero-shot-object-detection`.
- **`/pose` is the exception.** Its threshold and people cap change how many crops the pose model
  runs on, and the page says so.

## Coordinates

These fail silently, and no count-based assertion catches them. The `@slow` specs assert geometry.

- **Detection:** `percentage: false` is pinned in `useObjectDetector`. The default returns 0 to 1
  fractions, which pile every box into the top-left corner. `scaleDetections` maps boxes from the
  downscaled frame back to the source.
- **SAM:** a click is in CSS pixels and the canvas is sized to the source. `OverlayCanvas`'s `onPick`
  owns the conversion. A mis-mapped point still returns a plausible mask, so the spec asserts a
  coverage band.
- **Pose:** `post_process_pose_estimation` scales the heatmap peak by the box's size and never adds
  its origin. `vision/pose/pose.ts` adds it, or the skeleton floats beside the person. The spec
  asserts that the nose is above the ankles.

## `/zero-shot-image-classification`

- **It drives the text and vision towers separately** (`src/vision/zeroshot/`), so label embeddings
  are encoded once and reused. The pipeline re-encodes them on every call, about 40% of the work on a
  live feed.
- **The cache holds several prompt sets** (`TEXT_CACHE_LIMIT`), because the page compares two
  templates and a single entry would thrash. A checkpoint change clears it.
- **We own the last three steps:** normalise, scale, then softmax or sigmoid (`zeroshot/scoring.ts`).
  `scale` is `exp(logit_scale)` and `bias` is `logit_bias`, both read from the published weights
  ([values](../roadmaps/vision.md#35-zero-shot-image-classification--shipped-at-zero-shot-image-classification)).
- **A wrong scale fails silently.** Scores stay in [0, 1] and the ranking does not change. Only
  `just fe-e2e-zeroshot` catches it, by comparing with the full graph.
- **Run that parity check at fp32.** The full and split graphs are quantized separately, so at q8 a
  scale-100 softmax turns the difference into a gap of about 0.07.
- **Pass `hypothesis_template: "{}"` on any path that templates its own prompts.** The pipeline
  applies `"This is a photo of {}"` by default and would score a doubled template.
- **Store labels as bare nouns** (`cat`, not `a cat`), so that a template composes.

`/zero-shot-object-detection` is the opposite: the pipeline applies no template, so its queries keep
their articles (`"a person"`).

## `/background-removal`

- **Never threshold a matte.** `vision/matte.ts` blends (`src * a + bg * (1 - a)`) and the PNG keeps
  its alpha. A hard threshold cannot be undone downstream.
- **Check a new entry's `preprocessor_config.json`.** The pipeline takes an argmax branch when the
  processor has a `post_process_*_segmentation` method, and the soft edge is lost silently. Both
  current entries publish a plain `ImageFeatureExtractor`, which has none.
- **MODNet is a portrait model.** On anything else it returns a near-empty matte, not an error. That
  is why `PORTRAIT_SAMPLES` is listed first.
- **`Xenova/modnet` (Apache-2.0) is the default.** `briaai/RMBG-1.4` is non-commercial, and this repo
  is MIT. `ModelPicker` renders the restriction through `components/model/LicenceNote.tsx`.

## `/super-resolution`

- **Tiling (`vision/tile.ts`) is the correctness surface, and it fails silently.** A mis-assembled
  upscale is perfectly sharp.
  - Normalise by accumulated weight. This makes the identity round trip exact.
  - Keep the `+ 0.5` in the feather. Without it a zero-weight seam paints a black line.
  - Read only the top-left `scale x tile` region. `Swin2SRImageProcessor` pads to a multiple of 8,
    and a padded patch shifts every later tile.
- **Keep `dtypes: { wasm: "fp32" }`. It is a measurement.** At q8 the model scores 27.39 dB against
  bicubic's 27.55, so it is worse than not running it. At fp32 it scores 27.80
  (`just fe-e2e-superres`).

## `/image-to-3d`

- **Both runtimes appear here, and they do not mix.** Inference is `src/vision/`, unprojection is
  `vision/pointCloud.ts`, and the render pass is `src/webgpu/pointRenderer.ts` with
  `shaders/points.wgsl`. They meet in the route as a `Float32Array`.
- **Distance is the reciprocal of inverse depth.** Backwards, the scene is inside out and still looks
  like a point cloud.
- **Read bounds back from the float32 buffer**, not from the doubles that wrote it. Rounding can put
  a point just outside its bounds.
- **Draw instanced quads with depth testing.** WebGPU's `point-list` is always one pixel.
- **Write the vertex buffer once per inference and the camera uniform once per frame.**
- **The focal length is an assumption.** Relative depth carries no intrinsics, and the page says so
  beside the slider.

## Pages that answer part of a question

The page must state its limit, and a test asserts the copy.

- `/super-resolution` is the single-pass half of `image-to-image`. Editing is diffusion.
- `/image-to-3d` is the depth-to-cloud half of `image-to-3d`. Reconstruction is SD-derived.
- `/video-classification` is a frame-level baseline, because no video transformer has an ONNX export.
